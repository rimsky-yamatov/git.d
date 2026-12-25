module gitd.porcelain;

import std.algorithm, std.array, std.conv, std.file, std.path, std.stdio, std.string;
import gitd.util, gitd.repo, gitd.cli, gitd.objects, gitd.refs, gitd.revision, gitd.index,
    gitd.worktree, gitd.diff, gitd.merge, gitd.plumbing;

int cmdAdd(string[] args)
{
    auto all = takeFlag(args, "-A", "--all");
    auto rest = operands(args);
    auto repo = openRepo();
    needWorkTree(repo);
    if (all && !rest.length) rest = [repo.workTree];
    enforceGit(rest.length > 0, "nothing specified, nothing added");
    auto entries = loadIndex(repo);
    auto files = listWorkFiles(repo);
    foreach (arg; rest)
    {
        auto spec = repoPath(repo, arg);
        auto present = files.filter!(f => underSpec(f, spec)).array;
        auto gone = entries.filter!(e => underSpec(e.path, spec) && !present.canFind(e.path)
                && e.mode != gitlinkMode)
            .map!(e => e.path).array;
        enforceGit(present.length || gone.length || spec == "",
            "pathspec '" ~ arg ~ "' did not match any files");
        foreach (g; gone) removePath(entries, g);
        foreach (f; present) putEntry(entries, entryFor(repo, f, true));
    }
    saveIndex(repo, entries);
    return 0;
}

shared static this() { register("add", "add [-A] <path>...", &cmdAdd); }

int cmdRm(string[] args)
{
    auto cached = takeFlag(args, "--cached");
    auto recurse = takeFlag(args, "-r");
    auto force = takeFlag(args, "-f", "--force");
    auto repo = openRepo();
    needWorkTree(repo);
    auto entries = loadIndex(repo);
    auto head = commitFiles(repo, resolveRef(repo, "HEAD"));
    string[] doomed;
    foreach (arg; operands(args))
    {
        auto spec = repoPath(repo, arg);
        auto found = entries.filter!(e => underSpec(e.path, spec)).array;
        enforceGit(found.length > 0, "pathspec '" ~ arg ~ "' did not match any files");
        enforceGit(recurse || (found.length == 1 && found[0].path == spec),
            "not removing '" ~ arg ~ "' recursively without -r");
        foreach (e; found)
        {
            if (!force && !cached && exists(buildPath(repo.workTree, e.path)))
                enforceGit(e.path in head && head[e.path].id == e.id && !differs(repo, e.path, e.id, e.mode),
                    "'" ~ e.path ~ "' has changes (use --cached or -f)");
            doomed ~= e.path;
        }
    }
    foreach (path; doomed)
    {
        if (!cached) deleteWorkFile(repo, path);
        removePath(entries, path);
        writeln("rm '", path, "'");
    }
    saveIndex(repo, entries);
    return 0;
}

shared static this() { register("rm", "rm [--cached] [-r] [-f] <path>...", &cmdRm); }

int cmdMv(string[] args)
{
    auto rest = operands(args);
    enforceGit(rest.length == 2, "usage: mv <source> <destination>");
    auto repo = openRepo();
    auto from = repoPath(repo, rest[0]);
    auto to_ = repoPath(repo, rest[1]);
    auto full = buildPath(repo.workTree, to_);
    if (exists(full) && isDir(full)) to_ = buildPath(to_, baseName(from));
    auto entries = loadIndex(repo);
    auto moved = entries.filter!(e => underSpec(e.path, from)).array;
    enforceGit(from.length && moved.length, "bad source: " ~ rest[0]);
    enforceGit(!exists(buildPath(repo.workTree, to_)), "destination exists: " ~ rest[1]);
    checkSafePath(to_);
    prepareParents(repo, to_);
    rename(buildPath(repo.workTree, from), buildPath(repo.workTree, to_));
    foreach (e; moved)
    {
        removePath(entries, e.path);
        e.path = to_ ~ e.path[from.length .. $];
        putEntry(entries, e);
    }
    saveIndex(repo, entries);
    return 0;
}

shared static this() { register("mv", "mv <source> <destination>", &cmdMv); }

/// Writes a commit for the index and advances HEAD.
string makeCommit(Repo repo, string message, string[] parents, string author = null)
{
    auto c = Commit(writeTree(repo, loadIndex(repo)), parents,
        author is null ? signature(repo, "AUTHOR") : author, signature(repo, "COMMITTER"), message);
    auto id = writeObject(repo, "commit", buildCommit(c));
    updateHead(repo, id);
    return id;
}

/// Implements the -a behaviour of commit.
void stageTracked(Repo repo)
{
    auto entries = loadIndex(repo);
    foreach (e; entries.dup)
    {
        if (e.mode == gitlinkMode) continue;
        if (!exists(buildPath(repo.workTree, e.path)) && !isLink(repo, e.path)) removePath(entries, e.path);
        else putEntry(entries, entryFor(repo, e.path, true));
    }
    saveIndex(repo, entries);
}

/// True for symlinks, including dangling ones.
bool isLink(Repo repo, string rel)
{
    import core.sys.posix.sys.stat : stat_t, S_ISLNK;
    stat_t st;
    return statPath(buildPath(repo.workTree, rel), st) && S_ISLNK(st.st_mode);
}

int cmdCommit(string[] args)
{
    auto all = takeFlag(args, "-a");
    auto amend = takeFlag(args, "--amend");
    auto allowEmpty = takeFlag(args, "--allow-empty");
    auto quiet = takeFlag(args, "-q", "--quiet");
    auto messages = takeValues(args, "-m");
    enforceGit(operands(args).length == 0, "committing paths is not supported");
    auto repo = openRepo();
    needWorkTree(repo);
    if (all) stageTracked(repo);
    auto head = resolveRef(repo, "HEAD");
    auto mergeHead = readTextOr(buildPath(repo.gitDir, "MERGE_HEAD"), "").strip;
    string[] parents = head is null ? null : [head];
    string message = messages.join("\n\n");
    string author;
    if (amend)
    {
        enforceGit(head !is null && !mergeHead.length, "nothing to amend");
        auto old = readCommit(repo, head);
        parents = old.parents;
        author = old.author;
        if (!message.length) message = old.message;
    }
    else if (mergeHead.length)
    {
        parents ~= mergeHead;
        if (!message.length) message = readTextOr(buildPath(repo.gitDir, "MERGE_MSG"), "Merge");
    }
    message = message.strip;
    enforceGit(message.length > 0, "aborting commit due to empty commit message (use -m)");
    auto tree = writeTree(repo, loadIndex(repo));
    auto previous = parents.length ? readCommit(repo, parents[0]).tree : null;
    if (!allowEmpty && !amend && !mergeHead.length
        && (previous == tree || (previous is null && loadIndex(repo).length == 0)))
    {
        writeln("nothing to commit");
        return 1;
    }
    auto id = makeCommit(repo, message ~ "\n", parents, author);
    clearMergeState(repo);
    if (!quiet)
    {
        auto branch = currentBranch(repo);
        writefln("[%s %s] %s", branch is null ? "detached HEAD" : branch, id[0 .. 7], message.splitLines[0]);
    }
    return 0;
}

shared static this() { register("commit", "commit [-a] [--amend] [--allow-empty] -m <msg>", &cmdCommit); }

/// Removes the files that mark an unfinished merge.
void clearMergeState(Repo repo)
{
    foreach (name; ["MERGE_HEAD", "MERGE_MSG", "MERGE_MODE"])
    {
        auto p = buildPath(repo.gitDir, name);
        if (exists(p)) remove(p);
    }
}

/// Formats a signature timestamp like git log does.
string formatDate(string sig)
{
    import std.conv : to;
    import core.time : dur;
    import std.datetime.systime : SysTime, unixTimeToStdTime;
    import std.datetime.timezone : SimpleTimeZone;
    auto parts = sig.split(" ");
    auto zone = parts[$ - 1];
    auto sign = zone[0] == '-' ? -1 : 1;
    auto offset = sign * (zone[1 .. 3].to!int * 60 + zone[3 .. 5].to!int);
    auto t = SysTime(unixTimeToStdTime(parts[$ - 2].to!long),
        new immutable SimpleTimeZone(dur!"minutes"(offset)));
    static immutable days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
    static immutable months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
    return format("%s %s %s %02d:%02d:%02d %s %s", days[t.dayOfWeek], months[t.month - 1], t.day,
        t.hour, t.minute, t.second, t.year, zone);
}

/// Prints one commit in the medium or oneline format.
void printCommit(Repo repo, string id, bool oneline)
{
    auto c = readCommit(repo, id);
    auto lines = c.message.stripRight.splitLines;
    if (oneline)
    {
        writeln(id[0 .. 7], " ", lines.length ? lines[0] : "");
        return;
    }
    writeln("commit ", id);
    if (c.parents.length > 1) writeln("Merge: ", c.parents.map!(p => p[0 .. 7]).join(" "));
    writeln("Author: ", c.author[0 .. c.author.lastIndexOf('>') + 1]);
    writeln("Date:   ", formatDate(c.author));
    writeln();
    foreach (l; lines) writeln("    ", l);
}

int cmdLog(string[] args)
{
    auto oneline = takeFlag(args, "--oneline");
    auto limits = takeValues(args, "-n");
    auto rest = operands(args);
    auto repo = openRepo();
    auto starts = (rest.length ? rest : ["HEAD"]).map!(a => resolveCommit(repo, a)).array;
    auto list = walkCommits(repo, starts);
    if (limits.length) list = list[0 .. min($, limits[0].to!size_t)];
    foreach (i, id; list)
    {
        if (i && !oneline) writeln();
        printCommit(repo, id, oneline);
    }
    return 0;
}

shared static this() { register("log", "log [--oneline] [-n <count>] [<rev>...]", &cmdLog); }

/// Files of the index at stage zero.
FileRef[string] indexFiles(Repo repo)
{
    FileRef[string] r;
    foreach (e; loadIndex(repo))
        if (e.stage == 0) r[e.path] = FileRef(e.mode, e.id);
    return r;
}

/// Tracked files as they currently are on disk.
FileRef[string] diskFiles(Repo repo)
{
    FileRef[string] r;
    foreach (e; loadIndex(repo))
    {
        if (e.stage != 0) continue;
        if (!exists(buildPath(repo.workTree, e.path)) && !isLink(repo, e.path)) continue;
        if (e.mode == gitlinkMode) { r[e.path] = FileRef(e.mode, e.id); continue; }
        auto now = entryFor(repo, e.path, false);
        r[e.path] = FileRef(now.mode, now.id);
    }
    return r;
}

/// Writes the git style header and hunks for one path.
void printPatch(Repo repo, string path, FileRef a, FileRef b, bool fromDisk)
{
    string load(FileRef f, bool disk)
    {
        if (!f.id.length) return "";
        if (disk) return cast(string) blobContent(buildPath(repo.workTree, path)).idup;
        return cast(string) readTyped(repo, f.id, "blob").data.idup;
    }
    auto x = load(a, false), y = load(b, fromDisk);
    writefln("diff --git a/%s b/%s", path, path);
    if (!a.id.length) writefln("new file mode %06o", b.mode);
    else if (!b.id.length) writefln("deleted file mode %06o", a.mode);
    else if (a.mode != b.mode) writefln("old mode %06o\nnew mode %06o", a.mode, b.mode);
    if (a.id == b.id) return;
    enum none = "0000000";
    writefln("index %s..%s%s", a.id.length ? a.id[0 .. 7] : none, b.id.length ? b.id[0 .. 7] : none,
        a.mode == b.mode ? format(" %06o", a.mode) : "");
    auto from = a.id.length ? "a/" ~ path : "/dev/null";
    auto to_ = b.id.length ? "b/" ~ path : "/dev/null";
    if (x.representation.canFind(0) || y.representation.canFind(0))
        writefln("Binary files %s and %s differ", from, to_);
    else if (x.length || y.length)
        write("--- ", from, "\n+++ ", to_, "\n", unified(x, y));
}

int cmdDiff(string[] args)
{
    auto cached = takeFlag(args, "--cached", "--staged");
    auto names = takeFlag(args, "--name-only");
    auto repo = openRepo();
    string[] revs, specs;
    foreach (a; operands(args))
    {
        if (!exists(a) && resolveName(repo, a.split("~")[0].split("^")[0]) !is null) revs ~= a;
        else specs ~= repoPath(repo, a);
    }
    FileRef[string] left, right;
    bool disk;
    if (revs.length == 2)
    {
        left = commitFiles(repo, resolveCommit(repo, revs[0]));
        right = commitFiles(repo, resolveCommit(repo, revs[1]));
    }
    else if (cached)
    {
        left = commitFiles(repo, revs.length ? resolveCommit(repo, revs[0]) : resolveRef(repo, "HEAD"));
        right = indexFiles(repo);
    }
    else
    {
        left = revs.length ? commitFiles(repo, resolveCommit(repo, revs[0])) : indexFiles(repo);
        right = diskFiles(repo);
        disk = true;
    }
    bool[string] paths;
    foreach (p; left.byKey) paths[p] = true;
    foreach (p; right.byKey) paths[p] = true;
    foreach (path; paths.keys.sort)
    {
        if (specs.length && !specs.any!(s => underSpec(path, s))) continue;
        auto a = left.get(path, FileRef.init), b = right.get(path, FileRef.init);
        if (a == b) continue;
        if (names) writeln(path);
        else printPatch(repo, path, a, b, disk);
    }
    return 0;
}

shared static this() { register("diff", "diff [--cached] [--name-only] [<rev> [<rev>]] [<path>...]", &cmdDiff); }

int cmdShow(string[] args)
{
    auto rest = operands(args);
    auto repo = openRepo();
    auto id = revParse(repo, rest.length ? rest[0] : "HEAD");
    auto o = readObject(repo, id);
    if (o.type != "commit")
    {
        stdout.rawWrite(o.data);
        return 0;
    }
    printCommit(repo, id, false);
    auto c = readCommit(repo, id);
    if (c.parents.length > 1) return 0;
    writeln();
    auto left = commitFiles(repo, c.parents.length ? c.parents[0] : null);
    auto right = commitFiles(repo, id);
    bool[string] paths;
    foreach (p; left.byKey) paths[p] = true;
    foreach (p; right.byKey) paths[p] = true;
    foreach (path; paths.keys.sort)
    {
        auto a = left.get(path, FileRef.init), b = right.get(path, FileRef.init);
        if (a != b) printPatch(repo, path, a, b, false);
    }
    return 0;
}

shared static this() { register("show", "show [<object>]", &cmdShow); }

/// Changes grouped as git status shows them; values are status letters.
struct Status
{
    char[string] staged, unstaged;
    string[] untracked, unmerged;
}

Status computeStatus(Repo repo)
{
    Status s;
    auto head = commitFiles(repo, resolveRef(repo, "HEAD"));
    auto entries = loadIndex(repo);
    bool[string] known;
    foreach (e; entries)
    {
        if (e.stage != 0)
        {
            if (!(e.path in known)) s.unmerged ~= e.path;
            known[e.path] = true;
            continue;
        }
        known[e.path] = true;
        if (e.path !in head) s.staged[e.path] = 'A';
        else if (head[e.path] != FileRef(e.mode, e.id)) s.staged[e.path] = 'M';
        if (!exists(buildPath(repo.workTree, e.path)) && !isLink(repo, e.path)) s.unstaged[e.path] = 'D';
        else if (differs(repo, e.path, e.id, e.mode)) s.unstaged[e.path] = 'M';
    }
    foreach (path; head.byKey)
        if (path !in known) s.staged[path] = 'D';
    s.untracked = listWorkFiles(repo).filter!(f => f !in known).array;
    return s;
}

int cmdStatus(string[] args)
{
    auto brief = takeFlag(args, "-s", "--short", "--porcelain");
    auto repo = openRepo();
    needWorkTree(repo);
    auto s = computeStatus(repo);
    if (brief)
    {
        bool[string] paths;
        foreach (p; s.staged.byKey) paths[p] = true;
        foreach (p; s.unstaged.byKey) paths[p] = true;
        foreach (p; s.unmerged) paths[p] = true;
        foreach (p; paths.keys.sort)
        {
            if (s.unmerged.canFind(p)) writeln("UU ", p);
            else writeln(s.staged.get(p, ' '), s.unstaged.get(p, ' '), " ", p);
        }
        foreach (p; s.untracked) writeln("?? ", p);
        return 0;
    }
    printStatus(repo, s);
    return 0;
}

shared static this() { register("status", "status [-s]", &cmdStatus); }

/// Human readable status report.
void printStatus(Repo repo, Status s)
{
    auto branch = currentBranch(repo);
    writeln(branch is null ? "HEAD detached" : "On branch " ~ branch);
    if (resolveRef(repo, "HEAD") is null) writeln("\nNo commits yet");
    static string word(char c) { return c == 'A' ? "new file:   " : c == 'D' ? "deleted:    " : "modified:   "; }
    void section(string title, char[string] files)
    {
        if (!files.length) return;
        writeln("\n", title);
        foreach (p; files.keys.sort) writeln("\t", word(files[p]), p);
    }
    section("Changes to be committed:", s.staged);
    if (s.unmerged.length)
    {
        writeln("\nUnmerged paths:");
        foreach (p; s.unmerged) writeln("\tboth modified:   ", p);
    }
    section("Changes not staged for commit:", s.unstaged);
    if (s.untracked.length)
    {
        writeln("\nUntracked files:");
        foreach (p; s.untracked) writeln("\t", p);
    }
    if (!s.staged.length && !s.unstaged.length && !s.untracked.length && !s.unmerged.length)
        writeln("nothing to commit, working tree clean");
}

int cmdBranch(string[] args)
{
    auto force = takeFlag(args, "-D");
    auto remove_ = takeFlag(args, "-d") || force;
    auto rename_ = takeFlag(args, "-m");
    auto remotes = takeFlag(args, "-r");
    auto rest = operands(args);
    auto repo = openRepo();
    auto current = currentBranch(repo);
    if (remove_)
    {
        foreach (name; rest)
        {
            auto full = "refs/heads/" ~ name;
            auto id = resolveRef(repo, full);
            enforceGit(id !is null, "branch '" ~ name ~ "' not found");
            enforceGit(name != current, "cannot delete the checked out branch");
            enforceGit(force || isAncestor(repo, id, resolveCommit(repo, "HEAD")),
                "the branch '" ~ name ~ "' is not fully merged (use -D)");
            deleteRef(repo, full);
            writefln("Deleted branch %s (was %s).", name, id[0 .. 7]);
        }
    }
    else if (rename_)
    {
        enforceGit(current !is null && rest.length == 1, "usage: branch -m <new-name>");
        auto to_ = "refs/heads/" ~ rest[0];
        enforceGit(resolveRef(repo, to_) is null, "a branch named '" ~ rest[0] ~ "' already exists");
        auto id = resolveRef(repo, "HEAD");
        if (id !is null)
        {
            updateRef(repo, to_, id);
            deleteRef(repo, "refs/heads/" ~ current);
        }
        setSymbolic(repo, "HEAD", to_);
    }
    else if (rest.length) createBranch(repo, rest[0], rest.length > 1 ? rest[1] : "HEAD");
    else
    {
        auto prefix = remotes ? "refs/remotes/" : "refs/heads/";
        foreach (name; listRefs(repo, prefix).keys.sort)
        {
            auto short_ = name[prefix.length .. $];
            writeln(!remotes && short_ == current ? "* " : "  ", short_);
        }
    }
    return 0;
}

shared static this() { register("branch", "branch [-d|-D|-m|-r] [<name> [<start>]]", &cmdBranch); }

/// Creates refs/heads/name at the start revision.
void createBranch(Repo repo, string name, string start)
{
    auto full = "refs/heads/" ~ name;
    enforceGit(resolveRef(repo, full) is null, "a branch named '" ~ name ~ "' already exists");
    updateRef(repo, full, resolveCommit(repo, start));
}

int cmdTag(string[] args)
{
    auto remove_ = takeFlag(args, "-d");
    auto annotate = takeFlag(args, "-a");
    auto messages = takeValues(args, "-m");
    auto rest = operands(args);
    auto repo = openRepo();
    if (!rest.length)
    {
        foreach (name; listRefs(repo, "refs/tags/").keys.sort) writeln(name[10 .. $]);
        return 0;
    }
    auto full = "refs/tags/" ~ rest[0];
    if (remove_)
    {
        enforceGit(resolveRef(repo, full) !is null, "tag '" ~ rest[0] ~ "' not found");
        deleteRef(repo, full);
        return 0;
    }
    enforceGit(resolveRef(repo, full) is null, "tag '" ~ rest[0] ~ "' already exists");
    checkRefName(full);
    auto target = revParse(repo, rest.length > 1 ? rest[1] : "HEAD");
    if (annotate || messages.length)
    {
        enforceGit(messages.length > 0, "annotated tags need -m");
        auto text = "object " ~ target ~ "\ntype " ~ readObject(repo, target).type ~ "\ntag " ~ rest[0]
            ~ "\ntagger " ~ signature(repo, "COMMITTER") ~ "\n\n" ~ messages.join("\n\n") ~ "\n";
        target = writeObject(repo, "tag", cast(const(ubyte)[]) text);
    }
    updateRef(repo, full, target);
    return 0;
}

shared static this() { register("tag", "tag [-d] [-a -m <msg>] [<name> [<object>]]", &cmdTag); }

/// Checks out a branch name or, with detach, any commit.
void switchTo(Repo repo, string target, bool force = false)
{
    auto branch = "refs/heads/" ~ target;
    bool isBranch = resolveRef(repo, branch) !is null;
    auto id = isBranch ? resolveRef(repo, branch) : resolveCommit(repo, target);
    switchFiles(repo, commitFiles(repo, resolveRef(repo, "HEAD")), commitFiles(repo, id), force);
    if (isBranch) setSymbolic(repo, "HEAD", branch);
    else writeAtomic(buildPath(repo.gitDir, "HEAD"), id ~ "\n");
    stderr.writeln(isBranch ? "Switched to branch '" ~ target ~ "'" : "HEAD is now at " ~ id[0 .. 7]);
}

/// Restores files from the index, or index entries from a tree.
void restorePaths(Repo repo, string[] paths, FileRef[string] source, bool toIndex, bool toDisk)
{
    auto entries = loadIndex(repo);
    foreach (arg; paths)
    {
        auto spec = repoPath(repo, arg);
        bool matched;
        foreach (path; source.byKey)
        {
            if (!underSpec(path, spec)) continue;
            matched = true;
            if (toDisk) checkoutFile(repo, path, source[path]);
            if (toIndex)
            {
                IndexEntry e;
                e.path = path;
                e.mode = source[path].mode;
                e.id = source[path].id;
                putEntry(entries, toDisk ? entryFor(repo, path, false) : e);
            }
        }
        if (toIndex)
            foreach (old; entries.dup)
                if (underSpec(old.path, spec) && old.path !in source)
                {
                    matched = true;
                    removePath(entries, old.path);
                    if (toDisk) deleteWorkFile(repo, old.path);
                }
        enforceGit(matched, "pathspec '" ~ arg ~ "' did not match any files");
    }
    if (toIndex) saveIndex(repo, entries);
}

int cmdCheckout(string[] args)
{
    auto force = takeFlag(args, "-f", "--force");
    auto create = takeValues(args, "-b");
    auto repo = openRepo();
    needWorkTree(repo);
    auto sep = args.countUntil("--");
    if (sep >= 0)
    {
        auto before = operands(args[0 .. sep]);
        auto source = before.length ? commitFiles(repo, resolveCommit(repo, before[0])) : indexFiles(repo);
        restorePaths(repo, args[sep + 1 .. $], source, before.length > 0, true);
        return 0;
    }
    auto rest = operands(args);
    if (create.length)
    {
        auto start = rest.length ? rest[0] : "HEAD";
        if (resolveRef(repo, "HEAD") is null && !rest.length)
        {
            setSymbolic(repo, "HEAD", "refs/heads/" ~ create[0]);
            return 0;
        }
        createBranch(repo, create[0], start);
        switchTo(repo, create[0], force);
        return 0;
    }
    enforceGit(rest.length == 1, "usage: checkout [-f] [-b <name>] <rev>");
    switchTo(repo, rest[0], force);
    return 0;
}

shared static this() { register("checkout", "checkout [-f] [-b <name>] <rev> [-- <path>...]", &cmdCheckout); }

int cmdSwitch(string[] args)
{
    auto create = takeValues(args, "-c");
    auto detach = takeFlag(args, "--detach");
    auto rest = operands(args);
    auto repo = openRepo();
    needWorkTree(repo);
    if (create.length)
    {
        createBranch(repo, create[0], rest.length ? rest[0] : "HEAD");
        switchTo(repo, create[0]);
        return 0;
    }
    enforceGit(rest.length == 1, "usage: switch [-c <name>] <branch>");
    enforceGit(detach || resolveRef(repo, "refs/heads/" ~ rest[0]) !is null, "invalid reference: " ~ rest[0]);
    switchTo(repo, rest[0]);
    return 0;
}

shared static this() { register("switch", "switch [-c <name>] [--detach] <branch>", &cmdSwitch); }

int cmdRestore(string[] args)
{
    auto staged = takeFlag(args, "--staged", "-S");
    auto sources = takeValues(args, "--source");
    auto rest = operands(args);
    enforceGit(rest.length > 0, "you must specify path(s) to restore");
    auto repo = openRepo();
    needWorkTree(repo);
    FileRef[string] source;
    if (sources.length) source = commitFiles(repo, resolveCommit(repo, sources[0]));
    else source = staged ? commitFiles(repo, resolveRef(repo, "HEAD")) : indexFiles(repo);
    restorePaths(repo, rest, source, staged, !staged);
    return 0;
}

shared static this() { register("restore", "restore [--staged] [--source <rev>] <path>...", &cmdRestore); }

int cmdReset(string[] args)
{
    auto soft = takeFlag(args, "--soft");
    auto hard = takeFlag(args, "--hard");
    takeFlag(args, "--mixed");
    auto repo = openRepo();
    auto rest = operands(args);
    auto head = resolveRef(repo, "HEAD");
    auto target = head;
    if (rest.length && !exists(rest[0])) { target = resolveCommit(repo, rest[0]); rest = rest[1 .. $]; }
    if (rest.length)
    {
        enforceGit(!soft && !hard, "cannot do a soft or hard reset with paths");
        restorePaths(repo, rest, commitFiles(repo, target), true, false);
        return 0;
    }
    enforceGit(target !is null, "nothing to reset");
    if (hard) switchFiles(repo, commitFiles(repo, head), commitFiles(repo, target), true);
    else if (!soft) resetIndex(repo, commitFiles(repo, target));
    updateHead(repo, target);
    if (!soft) clearMergeState(repo);
    if (hard) writefln("HEAD is now at %s", target[0 .. 7]);
    return 0;
}

shared static this() { register("reset", "reset [--soft|--mixed|--hard] [<rev>] [<path>...]", &cmdReset); }

/// Rewrites the index to match files without touching the disk.
void resetIndex(Repo repo, FileRef[string] files)
{
    IndexEntry[string] old;
    foreach (e; loadIndex(repo))
        if (e.stage == 0) old[e.path] = e;
    IndexEntry[] entries;
    foreach (path, f; files)
    {
        if (path in old && old[path].id == f.id && old[path].mode == f.mode) entries ~= old[path];
        else
        {
            IndexEntry e;
            e.path = path;
            e.mode = f.mode;
            e.id = f.id;
            entries ~= e;
        }
    }
    saveIndex(repo, entries);
}

/// Writes conflict markers and the three index stages.
void writeConflicts(Repo repo, Conflict[] conflicts)
{
    auto entries = loadIndex(repo);
    foreach (c; conflicts)
    {
        removePath(entries, c.path);
        foreach (i, f; [c.base, c.ours, c.theirs])
        {
            if (!f.id.length) continue;
            IndexEntry e;
            e.path = c.path;
            e.mode = f.mode;
            e.id = f.id;
            e.stage = cast(int) i + 1;
            entries ~= e;
        }
        checkSafePath(c.path);
        deleteWorkFile(repo, c.path);
        prepareParents(repo, c.path);
        std.file.write(buildPath(repo.workTree, c.path), c.worktree);
    }
    saveIndex(repo, entries);
}

/// Merges commit theirs into HEAD. Returns 1 when conflicts remain.
int mergeCommit(Repo repo, string theirs, string label, bool noFastForward)
{
    auto head = resolveRef(repo, "HEAD");
    enforceGit(!exists(buildPath(repo.gitDir, "MERGE_HEAD")), "you have not concluded your merge");
    if (head !is null && isAncestor(repo, theirs, head))
    {
        writeln("Already up to date.");
        return 0;
    }
    auto ours = commitFiles(repo, head);
    if (head is null || (!noFastForward && isAncestor(repo, head, theirs)))
    {
        switchFiles(repo, ours, commitFiles(repo, theirs));
        updateHead(repo, theirs);
        writeln("Fast-forward to ", theirs[0 .. 7]);
        return 0;
    }
    auto base = mergeBase(repo, head, theirs);
    enforceGit(base !is null, "refusing to merge unrelated histories");
    enforceGit(indexFiles(repo) == ours, "commit your staged changes before merging");
    auto result = mergeFiles(repo, commitFiles(repo, base), ours, commitFiles(repo, theirs), label);
    auto target = result.files.dup;
    foreach (c; result.conflicts)
        if (c.path in ours) target[c.path] = ours[c.path];
    switchFiles(repo, ours, target);
    auto message = "Merge " ~ label ~ "\n";
    if (result.conflicts.length)
    {
        writeConflicts(repo, result.conflicts);
        writeAtomic(buildPath(repo.gitDir, "MERGE_HEAD"), theirs ~ "\n");
        writeAtomic(buildPath(repo.gitDir, "MERGE_MSG"), message);
        foreach (c; result.conflicts) writeln("CONFLICT (content): Merge conflict in ", c.path);
        writeln("Automatic merge failed; fix conflicts and then commit the result.");
        return 1;
    }
    auto id = makeCommit(repo, message, [head, theirs]);
    writeln("Merge made commit ", id[0 .. 7]);
    return 0;
}

int cmdMerge(string[] args)
{
    auto noff = takeFlag(args, "--no-ff");
    auto abort = takeFlag(args, "--abort");
    auto rest = operands(args);
    auto repo = openRepo();
    needWorkTree(repo);
    if (abort)
    {
        enforceGit(exists(buildPath(repo.gitDir, "MERGE_HEAD")), "there is no merge to abort");
        auto files = commitFiles(repo, resolveRef(repo, "HEAD"));
        switchFiles(repo, files, files, true);
        clearMergeState(repo);
        return 0;
    }
    enforceGit(rest.length == 1, "usage: merge [--no-ff] <commit>");
    return mergeCommit(repo, resolveCommit(repo, rest[0]), rest[0], noff);
}

shared static this() { register("merge", "merge [--no-ff] [--abort] <commit>", &cmdMerge); }
