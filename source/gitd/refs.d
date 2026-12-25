module gitd.refs;

import std.algorithm, std.array, std.file, std.path, std.string;
import gitd.util, gitd.repo;

/// Rejects names git would not accept.
void checkRefName(string name)
{
    bool bad = name.length == 0 || name.startsWith("/") || name.endsWith("/") || name.endsWith(".")
        || name.canFind("..") || name.canFind("//") || name.canFind("@{") || name.startsWith("-");
    foreach (char c; name)
        if (c <= ' ' || c == 127 || "~^:?*[\\".indexOf(c) >= 0) bad = true;
    foreach (part; name.split("/"))
        if (part.startsWith(".") || part.endsWith(".lock")) bad = true;
    enforceGit(!bad, "'" ~ name ~ "' is not a valid ref name");
}

unittest
{
    import std.exception : assertThrown;
    checkRefName("refs/heads/feature/x");
    assertThrown!GitError(checkRefName("refs/heads/../x"));
    assertThrown!GitError(checkRefName("a b"));
}

/// Parses the packed-refs file into name to id.
string[string] packedRefs(Repo r)
{
    string[string] result;
    foreach (line; readTextOr(buildPath(r.gitDir, "packed-refs"), "").splitLines)
    {
        if (line.length < 42 || line[0] == '#' || line[0] == '^') continue;
        result[line[41 .. $]] = line[0 .. 40];
    }
    return result;
}

/// Follows symbolic refs. Returns null when the ref does not exist.
string resolveRef(Repo r, string name, int depth = 0)
{
    enforceGit(depth < 8, "symbolic ref loop at " ~ name);
    auto text = readTextOr(buildPath(r.gitDir, name));
    if (text !is null)
    {
        text = text.strip;
        if (text.startsWith("ref: ")) return resolveRef(r, text[5 .. $], depth + 1);
        return isHexId(text) ? text : null;
    }
    auto packed = packedRefs(r);
    auto found = name in packed;
    return found ? *found : null;
}

/// Target of a symbolic ref such as HEAD, or null when detached.
string symbolicTarget(Repo r, string name = "HEAD")
{
    auto text = readTextOr(buildPath(r.gitDir, name), "").strip;
    return text.startsWith("ref: ") ? text[5 .. $] : null;
}

/// Short name of the checked out branch, or null.
string currentBranch(Repo r)
{
    auto t = symbolicTarget(r);
    return t !is null && t.startsWith("refs/heads/") ? t[11 .. $] : null;
}

/// Points a ref at an id.
void updateRef(Repo r, string name, string id)
{
    if (name != "HEAD") checkRefName(name);
    writeAtomic(buildPath(r.gitDir, name), id ~ "\n");
}

/// Makes name a symbolic ref to target.
void setSymbolic(Repo r, string name, string target)
{
    checkRefName(target);
    writeAtomic(buildPath(r.gitDir, name), "ref: " ~ target ~ "\n");
}

/// Updates the current branch, or HEAD itself when detached.
void updateHead(Repo r, string id)
{
    auto t = symbolicTarget(r);
    updateRef(r, t is null ? "HEAD" : t, id);
}

/// Removes a loose ref and its packed copy.
void deleteRef(Repo r, string name)
{
    checkRefName(name);
    auto path = buildPath(r.gitDir, name);
    if (exists(path)) remove(path);
    auto file = buildPath(r.gitDir, "packed-refs");
    if (!exists(file)) return;
    string[] kept;
    bool skipping;
    foreach (line; readTextOr(file).splitLines)
    {
        if (skipping && line.startsWith("^")) continue;
        skipping = line.length > 41 && line[41 .. $] == name;
        if (!skipping) kept ~= line;
    }
    writeAtomic(file, kept.join("\n") ~ "\n");
}

/// All refs whose name starts with prefix, merged from loose and packed.
string[string] listRefs(Repo r, string prefix = "refs/")
{
    string[string] result;
    foreach (name, id; packedRefs(r))
        if (name.startsWith(prefix)) result[name] = id;
    auto root = buildPath(r.gitDir, "refs");
    if (exists(root))
        foreach (e; dirEntries(root, SpanMode.depth))
        {
            if (!e.isFile || e.name.endsWith(".lock")) continue;
            auto name = relativePath(e.name, r.gitDir);
            if (!name.startsWith(prefix)) continue;
            auto id = resolveRef(r, name);
            if (id !is null) result[name] = id;
        }
    return result;
}
