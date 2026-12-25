module gitd.revision;

import std.algorithm, std.array, std.conv, std.file, std.path, std.string, std.ascii : isDigit;
import gitd.util, gitd.repo, gitd.objects, gitd.refs, gitd.pack;

/// Every object id that starts with prefix.
string[] matchPrefix(Repo r, string prefix)
{
    bool[string] found;
    if (prefix.length < 4 || prefix.length > 40 || !prefix.all!(c => "0123456789abcdef".canFind(c)))
        return null;
    auto dir = buildPath(r.gitDir, "objects", prefix[0 .. 2]);
    if (exists(dir))
        foreach (e; dirEntries(dir, SpanMode.shallow))
        {
            auto id = prefix[0 .. 2] ~ baseName(e.name);
            if (id.startsWith(prefix) && isHexId(id)) found[id] = true;
        }
    foreach (p; openPacks(r.gitDir))
        foreach (i; 0 .. p.count)
            if (p.idAt(i).startsWith(prefix)) found[p.idAt(i)] = true;
    return found.keys;
}

/// Resolves HEAD, ref names and object ids without suffixes.
string resolveName(Repo r, string name)
{
    if (name == "@") name = "HEAD";
    if (isHexId(name)) return name;
    foreach (candidate; [name, "refs/" ~ name, "refs/tags/" ~ name, "refs/heads/" ~ name,
            "refs/remotes/" ~ name, "refs/remotes/" ~ name ~ "/HEAD"])
    {
        if (candidate.canFind("..") || candidate.startsWith("/")) continue;
        if (candidate != name || name == "HEAD" || name.startsWith("refs/") || name.endsWith("_HEAD"))
        {
            auto id = resolveRef(r, candidate);
            if (id !is null) return id;
        }
    }
    auto matches = matchPrefix(r, name);
    enforceGit(matches.length < 2, "short object ID " ~ name ~ " is ambiguous");
    return matches.length ? matches[0] : null;
}

/// Follows annotated tags until a non-tag object.
string peel(Repo r, string id)
{
    while (true)
    {
        auto o = readObject(r, id);
        if (o.type != "tag") return id;
        auto text = cast(string) o.data.idup;
        enforceGit(text.startsWith("object ") && text.length > 47, "corrupt tag");
        id = text[7 .. 47];
    }
}

/// The n-th parent of a commit, counting from one.
string parentOf(Repo r, string id, int n, string spec)
{
    auto parents = readCommit(r, id).parents;
    enforceGit(n <= parents.length, "unknown revision: " ~ spec);
    return parents[n - 1];
}
