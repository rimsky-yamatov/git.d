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
