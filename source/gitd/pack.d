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

/// Scans a pack and computes the id of each entry, resolving deltas.
IndexRecord[] scanPack(const(ubyte)[] p, Obj delegate(string) external = null)
{
    enforceGit(p.length >= 32 && p[0 .. 4] == "PACK", "not a pack file");
    import std.digest.sha : sha1Of;
    auto sum = sha1Of(p[0 .. $ - 20]);
    enforceGit(sum[] == p[$ - 20 .. $], "pack checksum mismatch");
    auto count = be32(p, 8);
    size_t pos = 12;
    Obj[size_t] byOffset;
    size_t[string] offsetOf;
    IndexRecord[] records;
    foreach (i; 0 .. count)
    {
        auto h = parseHeader(p, pos);
        size_t used;
        auto data = inflatePrefix(p[h.dataPos .. $ - 20], used);
        enforceGit(data.length == h.size, "pack entry size mismatch");
        Obj o;
        if (h.type < 5) o = Obj(typeNames[h.type], data);
        else
        {
            Obj base;
            if (h.type == 6) base = byOffset[h.baseOffset];
            else if (auto at = h.baseId in offsetOf) base = byOffset[*at];
            else
            {
                enforceGit(external !is null, "missing delta base " ~ h.baseId);
                base = external(h.baseId);
            }
            o = Obj(base.type, applyDelta(base.data, data));
        }
        auto id = objectId(o.type, o.data);
        auto end = h.dataPos + used;
        records ~= IndexRecord(id, crc32Of(p[pos .. end]), pos);
        byOffset[pos] = o;
        offsetOf[id] = pos;
        pos = end;
    }
    return records;
}

/// Serialises the .idx file that accompanies a pack.
ubyte[] buildIndex(IndexRecord[] records, const(ubyte)[] packSum)
{
    records.sort!((a, b) => a.id < b.id);
    auto r = appender!(ubyte[]);
    r.put(cast(ubyte[])[0xff, 't', 'O', 'c']);
    r.put(put32(2));
    uint[256] fan;
    foreach (rec; records) fan[fromHex(rec.id[0 .. 2])[0]]++;
    uint total;
    foreach (f; fan) { total += f; r.put(put32(total)); }
    foreach (rec; records) r.put(fromHex(rec.id));
    foreach (rec; records) r.put(put32(rec.crc));
    ubyte[] large;
    foreach (rec; records)
    {
        if (rec.offset < 0x8000_0000) r.put(put32(rec.offset));
        else
        {
            r.put(put32(0x8000_0000 | (large.length / 8)));
            large ~= put32(rec.offset >> 32) ~ put32(rec.offset);
        }
    }
    r.put(large);
    r.put(packSum);
    import std.digest.sha : sha1Of;
    auto sum = sha1Of(r[]);
    r.put(sum[]);
    return r[];
}

/// Saves a received pack under objects/pack.
void storePack(string gitDir, const(ubyte)[] p, Obj delegate(string) external = null)
{
    auto records = scanPack(p, external);
    if (records.length == 0) return;
    auto sum = p[$ - 20 .. $];
    auto base = buildPath(gitDir, "objects", "pack", "pack-" ~ toHex(sum));
    writeAtomic(base ~ ".pack", p);
    writeAtomic(base ~ ".idx", buildIndex(records, sum));
}

/// An opened pack together with its sorted ids and offsets.
final class Pack
{
    ubyte[] idx;
    string packPath;
    private ubyte[] content;

    this(string idxPath)
    {
        idx = readBytes(idxPath);
        enforceGit(idx.length > 1032 && be32(idx, 0) == 0xff744f63 && be32(idx, 4) == 2,
            "unsupported pack index: " ~ idxPath);
        packPath = idxPath.setExtension("pack");
    }

    size_t count() const { return be32(idx, 8 + 255 * 4); }
    string idAt(size_t i) const { return toHex(idx[1032 + i * 20 .. 1052 + i * 20]); }

    size_t offsetAt(size_t i) const
    {
        auto table = 1032 + count * 24;
        size_t v = be32(idx, table + i * 4);
        if (!(v & 0x8000_0000)) return v;
        auto at = table + count * 4 + (v & 0x7fff_ffff) * 8;
        return (cast(size_t) be32(idx, at) << 32) | be32(idx, at + 4);
    }

    ptrdiff_t find(string id) const
    {
        size_t lo, hi = count;
        while (lo < hi)
        {
            auto mid = (lo + hi) / 2;
            auto cur = idAt(mid);
            if (cur == id) return mid;
            if (cur < id) lo = mid + 1;
            else hi = mid;
        }
        return -1;
    }

    Obj readAt(size_t offset, Obj delegate(string) external)
    {
        if (content is null) content = readBytes(packPath);
        auto h = parseHeader(content, offset);
        size_t used;
        auto data = inflatePrefix(content[h.dataPos .. $], used);
        if (h.type < 5) return Obj(typeNames[h.type], data);
        auto base = h.type == 6 ? readAt(h.baseOffset, external) : external(h.baseId);
        return Obj(base.type, applyDelta(base.data, data));
    }
}

/// Opens every pack of the repository, caching by path.
Pack[] openPacks(string gitDir)
{
    static Pack[string] cache;
    auto dir = buildPath(gitDir, "objects", "pack");
    Pack[] result;
    if (!exists(dir)) return result;
    foreach (e; dirEntries(dir, "*.idx", SpanMode.shallow))
    {
        if (e.name !in cache) cache[e.name] = new Pack(e.name);
        result ~= cache[e.name];
    }
    return result;
}

unittest
{
    auto objs = [Obj("blob", cast(ubyte[]) "a\n".dup), Obj("blob", cast(ubyte[]) "b\n".dup)];
    auto p = buildPack(objs);
    auto records = scanPack(p);
    assert(records.length == 2);
    assert(records[0].id == objectId("blob", objs[0].data));
}
