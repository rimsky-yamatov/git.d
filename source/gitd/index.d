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
