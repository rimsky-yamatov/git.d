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

/// Resolves expressions such as HEAD~2 or main^2.
string revParse(Repo r, string spec)
{
    auto cut = spec.indexOf('~');
    auto caret = spec.indexOf('^');
    if (cut < 0 || (caret >= 0 && caret < cut)) cut = caret;
    auto base = cut < 0 ? spec : spec[0 .. cut];
    auto rest = cut < 0 ? "" : spec[cut .. $];
    auto id = resolveName(r, base);
    enforceGit(id !is null, "ambiguous argument '" ~ spec ~ "': unknown revision or path");
    while (rest.length)
    {
        char op = rest[0];
        rest = rest[1 .. $];
        size_t digits;
        while (digits < rest.length && isDigit(rest[digits])) digits++;
        int n = digits ? rest[0 .. digits].to!int : 1;
        rest = rest[digits .. $];
        id = peel(r, id);
        if (op == '~')
            foreach (i; 0 .. n) id = parentOf(r, id, 1, spec);
        else if (op == '^')
        {
            if (n) id = parentOf(r, id, n, spec);
        }
        else throw new GitError("bad revision: " ~ spec);
    }
    return id;
}

/// Like revParse but always yields a commit id.
string resolveCommit(Repo r, string spec)
{
    auto id = peel(r, revParse(r, spec));
    enforceGit(readObject(r, id).type == "commit", spec ~ " is not a commit");
    return id;
}

/// Extracts the timestamp of a signature line.
long signatureTime(string sig)
{
    auto parts = sig.split(" ");
    return parts.length >= 2 ? parts[$ - 2].to!long : 0;
}

/// Commits reachable from starts but not from hidden, newest first.
string[] walkCommits(Repo r, string[] starts, string[] hidden = null)
{
    bool[string] seen;
    auto stack = hidden.dup;
    while (stack.length)
    {
        auto id = stack[$ - 1];
        stack = stack[0 .. $ - 1];
        if (id in seen) continue;
        seen[id] = true;
        stack.assumeSafeAppend();
        stack ~= readCommit(r, id).parents;
    }
    string[] queue, result;
    foreach (s; starts)
        if (s !in seen) { seen[s] = true; queue ~= s; }
    while (queue.length)
    {
        size_t best;
        long bestTime = long.min;
        foreach (i, q; queue)
        {
            auto t = signatureTime(readCommit(r, q).committer);
            if (t > bestTime) { best = i; bestTime = t; }
        }
        auto id = queue[best];
        queue = queue[0 .. best] ~ queue[best + 1 .. $];
        result ~= id;
        foreach (p; readCommit(r, id).parents)
            if (p !in seen) { seen[p] = true; queue ~= p; }
    }
    return result;
}

/// True when ancestor is reachable from descendant.
bool isAncestor(Repo r, string ancestor, string descendant)
{
    bool[string] seen;
    auto stack = [descendant];
    while (stack.length)
    {
        auto id = stack[$ - 1];
        stack = stack[0 .. $ - 1];
        if (id == ancestor) return true;
        if (id in seen) continue;
        seen[id] = true;
        stack = stack ~ readCommit(r, id).parents;
    }
    return false;
}
