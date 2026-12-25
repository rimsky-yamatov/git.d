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
