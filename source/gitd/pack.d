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

/// Parses the entry that starts at offset.
Header parseHeader(const(ubyte)[] p, size_t offset)
{
    size_t pos = offset;
    ubyte next() { enforceGit(pos < p.length, "truncated pack"); return p[pos++]; }
    Header h;
    auto b = next();
    h.type = (b >> 4) & 7;
    h.size = b & 15;
    int shift = 4;
    while (b & 0x80)
    {
        b = next();
        h.size |= cast(size_t)(b & 0x7f) << shift;
        shift += 7;
    }
    if (h.type == 6)
    {
        b = next();
        size_t back = b & 0x7f;
        while (b & 0x80)
        {
            b = next();
            back = ((back + 1) << 7) | (b & 0x7f);
        }
        enforceGit(back > 0 && back <= offset, "bad delta offset");
        h.baseOffset = offset - back;
    }
    else if (h.type == 7)
    {
        enforceGit(pos + 20 <= p.length, "truncated pack");
        h.baseId = toHex(p[pos .. pos + 20]);
        pos += 20;
    }
    else enforceGit(h.type >= 1 && h.type <= 4, "unknown pack entry type");
    h.dataPos = pos;
    return h;
}

/// Encodes the type and size header of a non-delta entry.
ubyte[] entryHeader(int type, size_t size)
{
    ubyte[] r;
    ubyte b = cast(ubyte)((type << 4) | (size & 15));
    size >>= 4;
    while (size)
    {
        r ~= b | 0x80;
        b = size & 0x7f;
        size >>= 7;
    }
    return r ~ b;
}

unittest
{
    auto bytes = entryHeader(3, 100_000);
    auto h = parseHeader(bytes, 0);
    assert(h.type == 3 && h.size == 100_000 && h.dataPos == bytes.length);
}

/// Builds a version 2 pack containing the objects without deltas.
ubyte[] buildPack(Obj[] objects)
{
    auto r = appender!(ubyte[]);
    r.put(cast(const(ubyte)[]) "PACK");
    r.put(put32(2));
    r.put(put32(objects.length));
    foreach (o; objects)
    {
        auto type = cast(int) typeNames[].countUntil(o.type);
        r.put(entryHeader(type, o.data.length));
        r.put(deflateBytes(o.data));
    }
    import std.digest.sha : sha1Of;
    auto sum = sha1Of(r[]);
    r.put(sum[]);
    return r[];
}

/// The id git assigns to an object of this type and content.
string objectId(string type, const(ubyte)[] data)
{
    import std.conv : to;
    return sha1Hex(cast(const(ubyte)[])(type ~ " " ~ data.length.to!string ~ "\0") ~ data);
}

unittest
{
    assert(objectId("blob", []) == "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391");
    assert(objectId("tree", []) == "4b825dc642cb6eb9a060e54bf8d69288fbee4904");
}

/// Data needed for one line of a pack index.
struct IndexRecord
{
    string id;
    uint crc;
    size_t offset;
}
