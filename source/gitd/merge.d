module gitd.merge;

import std.algorithm, std.array, std.string;
import gitd.util, gitd.repo, gitd.objects, gitd.revision, gitd.diff;

/// Merged text and whether conflict markers were needed.
struct Merged
{
    string text;
    bool conflict;
}

/// Combines the changes made to base by both sides.
Merged merge3(string base, string ours, string theirs, string label = "theirs")
{
    auto o = splitKeep(base), a = splitKeep(ours), b = splitKeep(theirs);
    auto ma = matchLines(o, a), mb = matchLines(o, b);
    auto r = appender!string;
    Merged result;
    size_t i, ia, ib;
    static string section(string[] lines)
    {
        auto s = lines.join;
        return s.length && !s.endsWith("\n") ? s ~ "\n" : s;
    }
    while (i < o.length || ia < a.length || ib < b.length)
    {
        if (i < o.length && ma[i] == ia && mb[i] == ib)
        {
            r.put(o[i]);
            i++; ia++; ib++;
            continue;
        }
        size_t k = i;
        while (k < o.length && (ma[k] < 0 || mb[k] < 0)) k++;
        size_t na = k < o.length ? ma[k] : a.length;
        size_t nb = k < o.length ? mb[k] : b.length;
        auto co = o[i .. k], ca = a[ia .. na], cb = b[ib .. nb];
        if (ca == co) r.put(cb.join);
        else if (cb == co || ca == cb) r.put(ca.join);
        else
        {
            result.conflict = true;
            r.put("<<<<<<< HEAD\n" ~ section(ca) ~ "=======\n" ~ section(cb) ~ ">>>>>>> " ~ label ~ "\n");
        }
        i = k; ia = na; ib = nb;
    }
    result.text = r[];
    return result;
}

unittest
{
    auto m = merge3("a\nb\nc\n", "A\nb\nc\n", "a\nb\nC\n");
    assert(!m.conflict && m.text == "A\nb\nC\n");
    assert(merge3("a\n", "b\n", "c\n").conflict);
}

/// The commit and everything reachable from it.
bool[string] ancestors(Repo r, string start)
{
    bool[string] seen;
    auto stack = [start];
    while (stack.length)
    {
        auto id = stack[$ - 1];
        stack = stack[0 .. $ - 1];
        if (id in seen) continue;
        seen[id] = true;
        stack = stack ~ readCommit(r, id).parents;
    }
    return seen;
}

/// Newest common ancestor that no other common ancestor descends from.
string mergeBase(Repo r, string a, string b)
{
    auto inA = ancestors(r, a);
    string[] common;
    foreach (id; ancestors(r, b).byKey)
        if (id in inA) common ~= id;
    bool[string] covered;
    foreach (c; common)
        foreach (p; readCommit(r, c).parents)
            if (p !in covered)
                foreach (x; ancestors(r, p).byKey) covered[x] = true;
    string best;
    long bestTime = long.min;
    foreach (c; common)
    {
        if (c in covered) continue;
        auto t = signatureTime(readCommit(r, c).committer);
        if (t > bestTime) { best = c; bestTime = t; }
    }
    return best;
}

/// A path that needs manual resolution; absent sides have an empty id.
struct Conflict
{
    string path;
    FileRef base, ours, theirs;
    ubyte[] worktree;
}

/// Outcome of merging two file sets.
struct TreeMerge
{
    FileRef[string] files;
    Conflict[] conflicts;
}

/// Three-way merge of the files of base, ours and theirs.
TreeMerge mergeFiles(Repo r, FileRef[string] base, FileRef[string] ours, FileRef[string] theirs, string label)
{
    TreeMerge result;
    bool[string] paths;
    foreach (set; [base, ours, theirs])
        foreach (p; set.byKey) paths[p] = true;
    foreach (path; paths.keys.sort)
    {
        auto o = base.get(path, FileRef.init);
        auto a = ours.get(path, FileRef.init);
        auto b = theirs.get(path, FileRef.init);
        FileRef pick;
        if (a == b || b == o) pick = a;
        else if (a == o) pick = b;
        else
        {
            mergeContent(r, result, path, o, a, b, label);
            continue;
        }
        if (pick.id.length) result.files[path] = pick;
    }
    return result;
}

/// Line merge for one path, recording a conflict when it cannot be solved.
void mergeContent(Repo r, ref TreeMerge result, string path, FileRef o, FileRef a, FileRef b, string label)
{
    import std.conv : octal;
    string blob(FileRef f) { return f.id.length ? cast(string) readTyped(r, f.id, "blob").data.idup : ""; }
    bool regular(FileRef f) { return f.mode == octal!100644 || f.mode == octal!100755; }
    if (!a.id.length || !b.id.length || !regular(a) || !regular(b))
    {
        auto keep = a.id.length ? a : b;
        result.conflicts ~= Conflict(path, o, a, b, readTyped(r, keep.id, "blob").data);
        return;
    }
    auto x = blob(a), y = blob(b), z = blob(o);
    bool binary = x.representation.canFind(0) || y.representation.canFind(0);
    auto m = binary ? Merged(x, true) : merge3(z, x, y, label);
    if (m.conflict) result.conflicts ~= Conflict(path, o, a, b, cast(ubyte[]) m.text.dup);
    else
    {
        auto mode = a.mode == o.mode ? b.mode : a.mode;
        result.files[path] = FileRef(mode, writeObject(r, "blob", cast(const(ubyte)[]) m.text));
    }
}
