module gitd.worktree;

import std.algorithm, std.array, std.file, std.path, std.string;
import core.sys.posix.sys.stat;
import gitd.util, gitd.repo, gitd.objects, gitd.index, gitd.ignore;

/// lstat wrapper; false when the path does not exist.
bool statPath(string path, out stat_t st)
{
    return lstat(path.toStringz, &st) == 0;
}

/// 100644, 100755 or 120000 for a stat result.
uint modeOf(const ref stat_t st)
{
    import std.conv : octal;
    if (S_ISLNK(st.st_mode)) return octal!120000;
    return (st.st_mode & octal!100) ? octal!100755 : octal!100644;
}

/// The bytes git stores for a file: link target for symlinks.
ubyte[] blobContent(string path)
{
    if (isSymlink(path)) return cast(ubyte[]) readLink(path).dup;
    return readBytes(path);
}

/// Hashes a work tree file and fills in its stat data. Optionally stores the blob.
IndexEntry entryFor(Repo r, string rel, bool store)
{
    import gitd.pack : objectId;
    auto full = buildPath(r.workTree, rel);
    stat_t st;
    enforceGit(statPath(full, st), "pathspec '" ~ rel ~ "' did not match any files");
    auto data = blobContent(full);
    IndexEntry e;
    e.ctime = cast(uint) st.st_ctime;
    e.mtime = cast(uint) st.st_mtime;
    e.dev = cast(uint) st.st_dev;
    e.ino = cast(uint) st.st_ino;
    e.uid = st.st_uid;
    e.gid = st.st_gid;
    e.size = cast(uint) st.st_size;
    e.mode = modeOf(st);
    e.id = store ? writeObject(r, "blob", data) : objectId("blob", data);
    e.path = rel;
    return e;
}

/// Patterns from info/exclude.
Pattern[] rootPatterns(Repo r)
{
    return parseIgnore(readTextOr(buildPath(r.gitDir, "info", "exclude"), ""));
}

/// Recursively lists files below dir, skipping ignored ones.
void scanDir(Repo r, string dir, Pattern[] patterns, ref string[] result, const bool[string] tracked)
{
    auto full = dir.length ? buildPath(r.workTree, dir) : r.workTree;
    auto base = dir.length ? dir ~ "/" : "";
    patterns = patterns ~ parseIgnore(readTextOr(buildPath(full, ".gitignore"), ""), base);
    foreach (e; dirEntries(full, SpanMode.shallow, false))
    {
        auto name = baseName(e.name);
        if (name == ".git") continue;
        auto rel = base ~ name;
        bool directory = !e.isSymlink && e.isDir;
        bool keep = rel in tracked || (directory && tracked.byKey.any!(t => t.startsWith(rel ~ "/")));
        if (!keep && isIgnored(patterns, rel, directory)) continue;
        if (directory)
        {
            if (!exists(buildPath(e.name, ".git"))) scanDir(r, rel, patterns, result, tracked);
        }
        else result ~= rel;
    }
}

/// Sorted tracked and untracked-but-not-ignored files.
string[] listWorkFiles(Repo r)
{
    needWorkTree(r);
    bool[string] tracked;
    foreach (e; loadIndex(r)) tracked[e.path] = true;
    string[] result;
    scanDir(r, "", rootPatterns(r), result, tracked);
    result.sort();
    return result;
}

/// Writes tree objects for the staged files and returns the root id.
string writeTree(Repo r, IndexEntry[] entries, string prefix = "")
{
    TreeEntry[] tree;
    bool[string] done;
    foreach (e; entries)
    {
        enforceGit(e.stage == 0, "error: you have unmerged paths: " ~ e.path);
        if (!e.path.startsWith(prefix)) continue;
        auto rest = e.path[prefix.length .. $];
        auto slash = rest.indexOf('/');
        if (slash < 0) tree ~= TreeEntry(e.mode, rest, e.id);
        else
        {
            auto dir = rest[0 .. slash];
            if (dir in done) continue;
            done[dir] = true;
            tree ~= TreeEntry(0x4000, dir, writeTree(r, entries, prefix ~ dir ~ "/"));
        }
    }
    return writeObject(r, "tree", buildTree(tree));
}

/// Ensures no parent of rel is a symlink or a plain file, creating directories.
void prepareParents(Repo r, string rel)
{
    auto parts = rel.split("/");
    auto cur = r.workTree;
    foreach (part; parts[0 .. $ - 1])
    {
        cur = buildPath(cur, part);
        stat_t st;
        if (statPath(cur, st))
        {
            if (S_ISDIR(st.st_mode)) continue;
            remove(cur);
        }
        mkdir(cur);
    }
}

/// Materialises a blob at rel with the given mode.
void checkoutFile(Repo r, string rel, FileRef f)
{
    import std.conv : octal;
    checkSafePath(rel);
    prepareParents(r, rel);
    auto full = buildPath(r.workTree, rel);
    stat_t st;
    if (statPath(full, st))
    {
        if (S_ISDIR(st.st_mode)) rmdirRecurse(full);
        else remove(full);
    }
    if (f.mode == octal!160000) { mkdirRecurse(full); return; }
    auto data = readTyped(r, f.id, "blob").data;
    if (f.mode == octal!120000) symlink(cast(string) data.idup, full);
    else
    {
        write(full, data);
        if (f.mode == octal!100755) setAttributes(full, octal!755);
    }
}

/// Removes a tracked file and any directories it leaves empty.
void deleteWorkFile(Repo r, string rel)
{
    checkSafePath(rel);
    auto full = buildPath(r.workTree, rel);
    stat_t st;
    if (!statPath(full, st) || S_ISDIR(st.st_mode)) return;
    auto dir = dirName(rel);
    for (auto d = dir; d != "."; d = dirName(d))
        if (statPath(buildPath(r.workTree, d), st) && S_ISLNK(st.st_mode)) return;
    remove(full);
    for (; dir != "."; dir = dirName(dir))
    {
        auto p = buildPath(r.workTree, dir);
        if (!dirEntries(p, SpanMode.shallow).empty) break;
        rmdir(p);
    }
}

/// True when the file on disk differs from the given blob.
bool differs(Repo r, string rel, string id, uint mode)
{
    auto full = buildPath(r.workTree, rel);
    stat_t st;
    if (mode == gitlinkMode) return !statPath(full, st) || !S_ISDIR(st.st_mode);
    if (!statPath(full, st) || S_ISDIR(st.st_mode)) return true;
    auto e = entryFor(r, rel, false);
    return e.id != id || e.mode != mode;
}

/// Fails when switching from old to target files would overwrite local work.
void checkOverwrite(Repo r, FileRef[string] old, FileRef[string] target)
{
    IndexEntry[string] staged;
    foreach (e; loadIndex(r)) staged[e.path] = e;
    string[] lost;
    foreach (path, f; target)
    {
        if (path in old && old[path] == f) continue;
        auto s = path in staged;
        auto full = buildPath(r.workTree, path);
        if (s && !(path in old && old[path].id == s.id) && s.id != f.id) lost ~= path;
        else if (exists(full) && !isDir(full) && differs(r, path, f.id, f.mode)
            && (!s || differs(r, path, s.id, s.mode))) lost ~= path;
    }
    foreach (path, f; old)
        if (path !in target && path in staged && exists(buildPath(r.workTree, path))
            && differs(r, path, staged[path].id, staged[path].mode)) lost ~= path;
    enforceGit(lost.length == 0,
        "Your local changes to the following files would be overwritten:\n\t" ~ lost.sort.join("\n\t"));
}

/// Updates disk and index from the old file set to the target one.
void switchFiles(Repo r, FileRef[string] old, FileRef[string] target, bool force = false)
{
    needWorkTree(r);
    if (!force) checkOverwrite(r, old, target);
    auto entries = loadIndex(r);
    bool[string] gone;
    foreach (path; old.byKey)
        if (path !in target) gone[path] = true;
    if (force)
        foreach (e; entries)
            if (e.path !in target) gone[e.path] = true;
    foreach (path; gone.byKey)
    {
        deleteWorkFile(r, path);
        removePath(entries, path);
    }
    foreach (path, f; target)
    {
        if (!force && path in old && old[path] == f) continue;
        checkoutFile(r, path, f);
        if (f.mode == gitlinkMode)
        {
            IndexEntry link;
            link.path = path;
            link.mode = f.mode;
            link.id = f.id;
            putEntry(entries, link);
        }
        else putEntry(entries, entryFor(r, path, false));
    }
    saveIndex(r, entries);
}
