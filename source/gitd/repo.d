module gitd.repo;

import std.file, std.path, std.process, std.string;
import gitd.util, gitd.config;

/// A repository on disk.
struct Repo
{
    string workTree;
    string gitDir;
}

/// Walks up from start until a .git directory or bare repository is found.
Repo openRepo(string start = ".")
{
    auto dir = buildNormalizedPath(absolutePath(start));
    while (true)
    {
        auto dot = buildPath(dir, ".git");
        if (exists(dot) && isDir(dot)) return Repo(dir, dot);
        if (exists(buildPath(dir, "HEAD")) && exists(buildPath(dir, "objects")))
            return Repo(null, dir);
        auto up = dirName(dir);
        enforceGit(up != dir, "not a git repository (or any of the parent directories): .git");
        dir = up;
    }
}

/// Creates an empty repository, leaving existing files alone.
Repo initRepo(string path, string branch = "main", bool bare = false)
{
    auto root = buildNormalizedPath(absolutePath(path));
    auto git = bare ? root : buildPath(root, ".git");
    foreach (d; ["objects/info", "objects/pack", "refs/heads", "refs/tags"])
        mkdirRecurse(buildPath(git, d));
    if (!exists(buildPath(git, "HEAD")))
        write(buildPath(git, "HEAD"), "ref: refs/heads/" ~ branch ~ "\n");
    if (!exists(buildPath(git, "config")))
        write(buildPath(git, "config"), "[core]\n\trepositoryformatversion = 0\n\tfilemode = true\n\tbare = "
            ~ (bare ? "true" : "false") ~ "\n");
    return Repo(bare ? null : root, git);
}

/// Fails for bare repositories.
void needWorkTree(Repo r)
{
    enforceGit(r.workTree !is null, "this operation must be run in a work tree");
}

/// Path of the per-user config file, or null.
string globalConfigPath()
{
    auto explicit = environment.get("GIT_CONFIG_GLOBAL");
    if (explicit !is null) return explicit;
    auto home = environment.get("HOME");
    return home is null ? null : buildPath(home, ".gitconfig");
}

/// Last value wins; the repository file overrides the global one.
string getConfig(Repo r, string key, string fallback = null)
{
    auto result = fallback;
    foreach (file; [globalConfigPath(), buildPath(r.gitDir, "config")])
    {
        if (file is null) continue;
        foreach (e; parseConfig(readTextOr(file, "")))
            if (e.key == key) result = e.value;
    }
    return result;
}

/// Stores a value in the repository config.
void putConfig(Repo r, string key, string value)
{
    auto file = buildPath(r.gitDir, "config");
    writeAtomic(file, setConfig(readTextOr(file, ""), key, value));
}
