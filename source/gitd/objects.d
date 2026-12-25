module gitd.objects;

import std.algorithm, std.array, std.conv, std.file, std.path, std.string;
import gitd.util, gitd.repo, gitd.pack;

/// Path of the loose object with this id.
string loosePath(Repo r, string id)
{
    return buildPath(r.gitDir, "objects", id[0 .. 2], id[2 .. $]);
}

/// True when the object is stored loose or packed.
bool hasObject(Repo r, string id)
{
    if (!isHexId(id)) return false;
    if (exists(loosePath(r, id))) return true;
    return openPacks(r.gitDir).any!(p => p.find(id) >= 0);
}

/// Stores an object and returns its id.
string writeObject(Repo r, string type, const(ubyte)[] data)
{
    auto id = objectId(type, data);
    if (!hasObject(r, id))
    {
        auto raw = cast(const(ubyte)[])(type ~ " " ~ data.length.to!string ~ "\0") ~ data;
        writeAtomic(loosePath(r, id), deflateBytes(raw));
    }
    return id;
}
