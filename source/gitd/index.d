module gitd.index;

import std.algorithm, std.array, std.file, std.path, std.string;
import gitd.util, gitd.repo;

/// One staged file.
struct IndexEntry
{
    uint ctime, ctimeNs, mtime, mtimeNs, dev, ino, mode, uid, gid, size;
    string id;
    int stage;
    string path;
}

/// Index order: path bytes first, then merge stage.
void sortIndex(ref IndexEntry[] e)
{
    e.sort!((a, b) => a.path == b.path ? a.stage < b.stage : a.path < b.path);
}
