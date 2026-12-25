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
