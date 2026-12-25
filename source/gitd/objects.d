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

/// Loads an object, failing when it is missing.
Obj readObject(Repo r, string id)
{
    enforceGit(isHexId(id), "not an object id: " ~ id);
    auto path = loosePath(r, id);
    if (exists(path))
    {
        auto raw = inflateBytes(readBytes(path));
        auto nul = raw.countUntil(0);
        enforceGit(nul > 0, "corrupt object " ~ id);
        auto head = cast(string) raw[0 .. nul].idup;
        auto type = head[0 .. head.indexOf(' ')];
        return Obj(type, raw[nul + 1 .. $]);
    }
    foreach (p; openPacks(r.gitDir))
    {
        auto at = p.find(id);
        if (at >= 0) return p.readAt(p.offsetAt(at), base => readObject(r, base));
    }
    throw new GitError("object not found: " ~ id);
}

/// Loads an object and checks its type.
Obj readTyped(Repo r, string id, string type)
{
    auto o = readObject(r, id);
    enforceGit(o.type == type, id ~ " is a " ~ o.type ~ ", not a " ~ type);
    return o;
}

/// One entry of a tree object.
struct TreeEntry
{
    uint mode;
    string name;
    string id;
}

/// Decodes the binary tree format.
TreeEntry[] parseTree(const(ubyte)[] d)
{
    TreeEntry[] result;
    while (d.length)
    {
        auto space = d.countUntil(' ');
        auto nul = d.countUntil(0);
        enforceGit(space > 0 && nul > space && nul + 21 <= d.length, "corrupt tree");
        uint mode;
        foreach (c; d[0 .. space]) mode = mode * 8 + (c - '0');
        result ~= TreeEntry(mode, (cast(const(char)[]) d[space + 1 .. nul]).idup,
            toHex(d[nul + 1 .. nul + 21]));
        d = d[nul + 21 .. $];
    }
    return result;
}

/// Encodes entries, sorting directories as if they ended with a slash.
ubyte[] buildTree(TreeEntry[] entries)
{
    static string sortKey(TreeEntry e) { return e.mode == 0x4000 ? e.name ~ "/" : e.name; }
    entries.sort!((a, b) => sortKey(a) < sortKey(b));
    ubyte[] r;
    foreach (e; entries)
    {
        r ~= cast(const(ubyte)[]) format("%o %s", e.mode, e.name);
        r ~= 0;
        r ~= fromHex(e.id);
    }
    return r;
}

unittest
{
    auto id = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391";
    auto t = [TreeEntry(0x4000, "a", id), TreeEntry(33188, "a.c", id)];
    auto parsed = parseTree(buildTree(t));
    assert(parsed[0].name == "a.c" && parsed[1].name == "a");
}

/// The fields of a commit object.
struct Commit
{
    string tree;
    string[] parents;
    string author;
    string committer;
    string message;
}

/// Decodes a commit.
Commit parseCommit(const(ubyte)[] d)
{
    auto text = cast(string) d.idup;
    auto split = text.indexOf("\n\n");
    Commit c;
    c.message = split < 0 ? "" : text[split + 2 .. $];
    foreach (line; (split < 0 ? text : text[0 .. split]).split("\n"))
    {
        if (line.startsWith("tree ")) c.tree = line[5 .. $];
        else if (line.startsWith("parent ")) c.parents ~= line[7 .. $];
        else if (line.startsWith("author ")) c.author = line[7 .. $];
        else if (line.startsWith("committer ")) c.committer = line[10 .. $];
    }
    return c;
}

/// Reads and parses a commit.
Commit readCommit(Repo r, string id)
{
    return parseCommit(readTyped(r, id, "commit").data);
}

/// Encodes a commit object body.
ubyte[] buildCommit(Commit c)
{
    auto s = "tree " ~ c.tree ~ "\n";
    foreach (p; c.parents) s ~= "parent " ~ p ~ "\n";
    s ~= "author " ~ c.author ~ "\ncommitter " ~ c.committer ~ "\n\n" ~ c.message;
    return cast(ubyte[]) s.dup;
}

/// Mode and blob id of one file.
struct FileRef
{
    uint mode;
    string id;
}

/// Collects every non-directory below the tree, keyed by path.
void flattenTree(Repo r, string tree, ref FileRef[string] files, string prefix = "")
{
    foreach (e; parseTree(readTyped(r, tree, "tree").data))
    {
        auto path = prefix ~ e.name;
        checkSafePath(path);
        if (e.mode == 0x4000) flattenTree(r, e.id, files, path ~ "/");
        else files[path] = FileRef(e.mode, e.id);
    }
}

/// All files recorded by a commit, or nothing for a null id.
FileRef[string] commitFiles(Repo r, string commit)
{
    FileRef[string] files;
    if (commit !is null) flattenTree(r, readCommit(r, commit).tree, files);
    return files;
}
