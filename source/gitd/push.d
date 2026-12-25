module gitd.push;

import std.algorithm, std.array, std.string;
import gitd.util, gitd.repo, gitd.objects, gitd.revision, gitd.pack, gitd.pktline, gitd.transport;

/// Adds every object reachable from start that is not in seen.
void reachable(Repo r, string start, ref bool[string] seen, ref string[] order)
{
    auto stack = [start];
    while (stack.length)
    {
        auto id = stack[$ - 1];
        stack = stack[0 .. $ - 1];
        if (id in seen) continue;
        seen[id] = true;
        order ~= id;
        auto o = readObject(r, id);
        if (o.type == "commit")
        {
            auto c = parseCommit(o.data);
            stack = stack ~ c.tree ~ c.parents;
        }
        else if (o.type == "tree")
        {
            foreach (e; parseTree(o.data))
                if ((e.mode & 0xf000) != 0xe000) stack = stack ~ e.id;
        }
        else if (o.type == "tag")
            stack = stack ~ (cast(string) o.data[7 .. 47].idup);
    }
}

/// A requested change of one remote ref; newId is null to delete.
struct RefUpdate
{
    string name;
    string newId;
    bool force;
    string oldId;
}

enum zeroId = "0000000000000000000000000000000000000000";

/// Explains why an update is refused, or returns null.
string rejection(Repo r, RefUpdate u)
{
    if (u.force || u.newId is null || u.oldId == zeroId) return null;
    if (!u.name.startsWith("refs/heads/")) return "already exists";
    if (!hasObject(r, u.oldId)) return "fetch first";
    return isAncestor(r, u.oldId, u.newId) ? null : "non-fast-forward";
}

/// Objects reachable from the new values but from no advertised ref.
Obj[] objectsToSend(Repo r, RefUpdate[] updates, Advert advert)
{
    bool[string] seen;
    string[] skipped, send;
    foreach (id; advert.refs.byValue)
        if (hasObject(r, id)) reachable(r, id, seen, skipped);
    foreach (u; updates)
        if (u.newId !is null) reachable(r, u.newId, seen, send);
    return send.map!(id => readObject(r, id)).array;
}

/// Command list, flush and pack.
ubyte[] receiveRequest(RefUpdate[] updates, Obj[] objects)
{
    ubyte[] r;
    foreach (i, u; updates)
        r ~= pkt(u.oldId ~ " " ~ (u.newId is null ? zeroId : u.newId) ~ " " ~ u.name
            ~ (i == 0 ? "\0 report-status side-band-64k agent=gitd" : "") ~ "\n");
    r ~= cast(const(ubyte)[]) flushPkt;
    if (updates.any!(u => u.newId !is null)) r ~= buildPack(objects);
    return r;
}

/// Throws when the server did not accept everything.
void checkReport(const(ubyte)[] report)
{
    bool unpacked;
    string[] failures;
    while (report.length)
    {
        auto p = readPacket(report);
        if (p.flush) continue;
        auto line = (cast(const(char)[]) p.data).idup.chomp("\n");
        if (line == "unpack ok") unpacked = true;
        else if (line.startsWith("unpack ")) failures ~= line;
        else if (line.startsWith("ng ")) failures ~= line[3 .. $];
    }
    enforceGit(unpacked && !failures.length, "failed to push: " ~ failures.join(", "));
}

/// Performs the push and returns the updates that changed something.
RefUpdate[] pushRefs(Repo r, string url, RefUpdate[] updates)
{
    auto conn = connect(url, "git-receive-pack");
    scope (success) conn.close();
    auto advert = conn.advertise();
    RefUpdate[] wanted;
    foreach (u; updates)
    {
        u.oldId = advert.refs.get(u.name, zeroId);
        if (u.oldId == (u.newId is null ? zeroId : u.newId)) continue;
        auto why = rejection(r, u);
        enforceGit(why is null, "[rejected] " ~ u.name ~ " (" ~ why ~ ")");
        wanted ~= u;
    }
    if (!wanted.length) return null;
    enforceGit(advert.caps.canFind("report-status"), "server lacks report-status");
    auto response = conn.exchange(receiveRequest(wanted, objectsToSend(r, wanted, advert)));
    checkReport(advert.caps.canFind("side-band-64k") ? sideBand(response) : response);
    return wanted;
}
