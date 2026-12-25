module gitd.pack;

import std.algorithm, std.array, std.file, std.path, std.string;
import gitd.util, gitd.delta;

/// A decoded git object.
struct Obj
{
    string type;
    ubyte[] data;
}

immutable string[8] typeNames = ["", "commit", "tree", "blob", "tag", "", "ofs", "ref"];

/// Header of one pack entry.
struct Header
{
    int type;
    size_t size;
    size_t dataPos;
    size_t baseOffset;
    string baseId;
}
