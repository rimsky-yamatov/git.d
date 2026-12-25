module gitd.worktree;

import std.algorithm, std.array, std.file, std.path, std.string;
import core.sys.posix.sys.stat;
import gitd.util, gitd.repo, gitd.objects, gitd.index, gitd.ignore;

/// lstat wrapper; false when the path does not exist.
bool statPath(string path, out stat_t st)
{
    return lstat(path.toStringz, &st) == 0;
}
