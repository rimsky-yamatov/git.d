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

/// Parses index versions 2 and 3.
IndexEntry[] parseIndex(const(ubyte)[] d)
{
    enforceGit(d.length >= 32 && d[0 .. 4] == "DIRC", "bad index file");
    auto ver = be32(d, 4);
    enforceGit(ver == 2 || ver == 3, "unsupported index version");
    auto count = be32(d, 8);
    size_t pos = 12;
    IndexEntry[] result;
    foreach (i; 0 .. count)
    {
        auto start = pos;
        uint[10] f;
        foreach (k; 0 .. 10) f[k] = be32(d, pos + k * 4);
        IndexEntry e;
        e.ctime = f[0]; e.ctimeNs = f[1]; e.mtime = f[2]; e.mtimeNs = f[3]; e.dev = f[4];
        e.ino = f[5]; e.mode = f[6]; e.uid = f[7]; e.gid = f[8]; e.size = f[9];
        enforceGit(pos + 62 <= d.length, "truncated index");
        e.id = toHex(d[pos + 40 .. pos + 60]);
        auto flags = (d[pos + 60] << 8) | d[pos + 61];
        e.stage = (flags >> 12) & 3;
        pos += 62 + ((flags & 0x4000) ? 2 : 0);
        auto len = d[pos .. $].countUntil(0);
        enforceGit(len >= 0, "truncated index");
        e.path = (cast(const(char)[]) d[pos .. pos + len]).idup;
        checkSafePath(e.path);
        pos = start + ((pos + len - start + 8) & ~cast(size_t) 7);
        result ~= e;
    }
    return result;
}

/// Serialises a version 2 index with its checksum.
ubyte[] buildIndexFile(IndexEntry[] entries)
{
    sortIndex(entries);
    auto r = appender!(ubyte[]);
    r.put(cast(const(ubyte)[]) "DIRC");
    r.put(put32(2));
    r.put(put32(entries.length));
    foreach (e; entries)
    {
        auto start = r[].length;
        foreach (v; [e.ctime, e.ctimeNs, e.mtime, e.mtimeNs, e.dev, e.ino, e.mode, e.uid, e.gid, e.size])
            r.put(put32(v));
        r.put(fromHex(e.id));
        auto flags = (e.stage << 12) | min(e.path.length, 0xfff);
        r.put(cast(ubyte)(flags >> 8));
        r.put(cast(ubyte) flags);
        r.put(cast(const(ubyte)[]) e.path);
        auto pad = 8 - (r[].length - start) % 8;
        foreach (i; 0 .. pad) r.put(cast(ubyte) 0);
    }
    import std.digest.sha : sha1Of;
    auto sum = sha1Of(r[]);
    r.put(sum[]);
    return r[];
}

unittest
{
    IndexEntry e;
    e.mode = 33188;
    e.id = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391";
    e.path = "dir/file";
    auto back = parseIndex(buildIndexFile([e]));
    assert(back.length == 1 && back[0].path == "dir/file" && back[0].mode == 33188);
}

/// Reads .git/index; a missing file is an empty index.
IndexEntry[] loadIndex(Repo r)
{
    auto path = buildPath(r.gitDir, "index");
    return exists(path) ? parseIndex(readBytes(path)) : null;
}

/// Writes .git/index atomically.
void saveIndex(Repo r, IndexEntry[] entries)
{
    writeAtomic(buildPath(r.gitDir, "index"), buildIndexFile(entries));
}

/// Removes every stage of a path.
void removePath(ref IndexEntry[] entries, string path)
{
    entries = entries.filter!(e => e.path != path).array;
}

/// Stages an entry, dropping anything that conflicts with it.
void putEntry(ref IndexEntry[] entries, IndexEntry n)
{
    entries = entries.filter!(e => e.path != n.path && !e.path.startsWith(n.path ~ "/")
        && !n.path.startsWith(e.path ~ "/")).array;
    entries ~= n;
}

/// Mode of a submodule (gitlink) entry: 160000 octal.
enum gitlinkMode = 0xe000;
