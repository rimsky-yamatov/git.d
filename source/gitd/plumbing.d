module gitd.plumbing;

import std.algorithm, std.array, std.conv, std.file, std.path, std.stdio, std.string;
import gitd.util, gitd.repo, gitd.cli, gitd.objects, gitd.pack, gitd.refs, gitd.revision,
    gitd.index, gitd.worktree, gitd.merge;

int cmdVersion(string[] args)
{
    writeln("gitd version 0.1.0");
    return 0;
}

shared static this() { register("version", "version", &cmdVersion); }

int cmdHelp(string[] args)
{
    writeln("usage: gitd [-C <path>] <command> [<args>]\n");
    foreach (name; commands.keys.sort)
        writeln("   ", commands[name].usage);
    return 0;
}

shared static this() { register("help", "help", &cmdHelp); }

int cmdInit(string[] args)
{
    auto bare = takeFlag(args, "--bare");
    auto quiet = takeFlag(args, "-q", "--quiet");
    auto branch = takeValues(args, "-b");
    auto rest = operands(args);
    auto repo = initRepo(rest.length ? rest[0] : ".", branch.length ? branch[0] : "main", bare);
    if (!quiet) writeln("Initialized empty Git repository in ", repo.gitDir, "/");
    return 0;
}

shared static this() { register("init", "init [--bare] [-b <branch>] [<dir>]", &cmdInit); }

int cmdHashObject(string[] args)
{
    auto store = takeFlag(args, "-w");
    auto types = takeValues(args, "-t");
    auto type = types.length ? types[0] : "blob";
    enforceGit(["blob", "tree", "commit", "tag"].canFind(type), "invalid object type");
    auto stdinMode = takeFlag(args, "--stdin");
    ubyte[][] inputs;
    if (stdinMode)
    {
        ubyte[] data;
        foreach (chunk; stdin.byChunk(65536)) data ~= chunk;
        inputs ~= data;
    }
    foreach (file; operands(args)) inputs ~= readBytes(file);
    foreach (data; inputs)
        writeln(store ? writeObject(openRepo(), type, data) : objectId(type, data));
    return 0;
}

shared static this() { register("hash-object", "hash-object [-w] [-t <type>] [--stdin] <file>...", &cmdHashObject); }

int cmdCatFile(string[] args)
{
    auto pretty = takeFlag(args, "-p");
    auto type = takeFlag(args, "-t");
    auto size = takeFlag(args, "-s");
    auto exists_ = takeFlag(args, "-e");
    auto rest = operands(args);
    auto repo = openRepo();
    enforceGit(rest.length == (pretty || type || size || exists_ ? 1 : 2), "usage: cat-file (-p|-t|-s|-e|<type>) <object>");
    auto id = revParse(repo, rest[$ - 1]);
    if (exists_) return hasObject(repo, id) ? 0 : 1;
    auto o = readObject(repo, id);
    if (type) writeln(o.type);
    else if (size) writeln(o.data.length);
    else if (pretty && o.type == "tree")
        foreach (e; parseTree(o.data))
            writefln("%06o %s %s\t%s", e.mode, typeOfMode(e.mode), e.id, e.name);
    else
    {
        if (!pretty) enforceGit(o.type == rest[0], "bad file");
        stdout.rawWrite(o.data);
    }
    return 0;
}

/// Object type implied by a tree entry mode.
string typeOfMode(uint mode)
{
    return mode == 0x4000 ? "tree" : mode == 0xe000 ? "commit" : "blob";
}

shared static this() { register("cat-file", "cat-file (-p|-t|-s|-e) <object>", &cmdCatFile); }

int cmdLsTree(string[] args)
{
    auto recurse = takeFlag(args, "-r");
    auto names = takeFlag(args, "--name-only");
    auto rest = operands(args);
    enforceGit(rest.length == 1, "usage: ls-tree [-r] [--name-only] <tree-ish>");
    auto repo = openRepo();
    auto id = peel(repo, revParse(repo, rest[0]));
    if (readObject(repo, id).type == "commit") id = readCommit(repo, id).tree;
    void list(string tree, string prefix)
    {
        foreach (e; parseTree(readTyped(repo, tree, "tree").data))
        {
            if (recurse && e.mode == 0x4000) { list(e.id, prefix ~ e.name ~ "/"); continue; }
            if (names) writeln(prefix, e.name);
            else writefln("%06o %s %s\t%s%s", e.mode, typeOfMode(e.mode), e.id, prefix, e.name);
        }
    }
    list(id, "");
    return 0;
}

shared static this() { register("ls-tree", "ls-tree [-r] [--name-only] <tree-ish>", &cmdLsTree); }

int cmdLsFiles(string[] args)
{
    auto stage = takeFlag(args, "-s", "--stage");
    auto repo = openRepo();
    foreach (e; loadIndex(repo))
    {
        if (stage) writefln("%06o %s %s\t%s", e.mode, e.id, e.stage, e.path);
        else writeln(e.path);
    }
    return 0;
}

shared static this() { register("ls-files", "ls-files [-s]", &cmdLsFiles); }

int cmdWriteTree(string[] args)
{
    auto repo = openRepo();
    writeln(writeTree(repo, loadIndex(repo)));
    return 0;
}

shared static this() { register("write-tree", "write-tree", &cmdWriteTree); }

/// "+0900" style offset of the local time zone at the given time.
string localOffset(long unixTime)
{
    import std.datetime.systime : SysTime, unixTimeToStdTime;
    import std.datetime.timezone : LocalTime;
    import std.math : abs;
    auto t = SysTime(unixTimeToStdTime(unixTime), LocalTime());
    auto minutes = t.utcOffset.total!"minutes";
    return format("%s%02d%02d", minutes < 0 ? '-' : '+', abs(minutes) / 60, abs(minutes) % 60);
}

/// Author or committer line from environment and config.
string signature(Repo r, string role)
{
    import std.process : environment;
    import std.datetime.systime : Clock;
    auto name = environment.get("GIT_" ~ role ~ "_NAME", getConfig(r, "user.name"));
    auto email = environment.get("GIT_" ~ role ~ "_EMAIL", getConfig(r, "user.email"));
    enforceGit(name.length && email.length, "please tell me who you are (set user.name and user.email)");
    auto date = environment.get("GIT_" ~ role ~ "_DATE");
    if (date is null)
    {
        auto now = Clock.currTime.toUnixTime;
        date = now.to!string ~ " " ~ localOffset(now);
    }
    else date = date.chompPrefix("@");
    enforceGit((name ~ email ~ date).indexOf('\n') < 0, "newline in identity");
    return name ~ " <" ~ email ~ "> " ~ date;
}

int cmdCommitTree(string[] args)
{
    auto repo = openRepo();
    auto parents = takeValues(args, "-p").map!(p => resolveCommit(repo, p)).array;
    auto messages = takeValues(args, "-m");
    auto rest = operands(args);
    enforceGit(rest.length == 1 && messages.length, "usage: commit-tree <tree> [-p <parent>]... -m <msg>");
    auto c = Commit(revParse(repo, rest[0]), parents, signature(repo, "AUTHOR"),
        signature(repo, "COMMITTER"), messages.join("\n\n") ~ "\n");
    writeln(writeObject(repo, "commit", buildCommit(c)));
    return 0;
}

shared static this() { register("commit-tree", "commit-tree <tree> [-p <parent>] -m <msg>", &cmdCommitTree); }

int cmdRevParse(string[] args)
{
    auto repo = openRepo();
    auto abbrev = takeFlag(args, "--short");
    foreach (a; args)
    {
        if (a == "--git-dir") writeln(repo.gitDir);
        else if (a == "--show-toplevel") writeln(repo.workTree);
        else
        {
            auto id = revParse(repo, a);
            writeln(abbrev ? id[0 .. 7] : id);
        }
    }
    return 0;
}

shared static this() { register("rev-parse", "rev-parse [--short] <rev>...", &cmdRevParse); }

int cmdRevList(string[] args)
{
    auto repo = openRepo();
    auto count = takeFlag(args, "--count");
    string[] starts, hidden;
    foreach (a; operands(args))
    {
        auto dots = a.indexOf("..");
        if (a.startsWith("^")) hidden ~= resolveCommit(repo, a[1 .. $]);
        else if (dots > 0)
        {
            hidden ~= resolveCommit(repo, a[0 .. dots]);
            starts ~= resolveCommit(repo, a[dots + 2 .. $]);
        }
        else starts ~= resolveCommit(repo, a);
    }
    auto list = walkCommits(repo, starts, hidden);
    if (count) writeln(list.length);
    else foreach (id; list) writeln(id);
    return 0;
}

shared static this() { register("rev-list", "rev-list [--count] <rev>...", &cmdRevList); }

int cmdShowRef(string[] args)
{
    auto refs = listRefs(openRepo());
    foreach (name; refs.keys.sort) writeln(refs[name], " ", name);
    return refs.length ? 0 : 1;
}

shared static this() { register("show-ref", "show-ref", &cmdShowRef); }

int cmdUpdateRef(string[] args)
{
    auto remove_ = takeFlag(args, "-d");
    auto rest = operands(args);
    auto repo = openRepo();
    enforceGit(rest.length == (remove_ ? 1 : 2), "usage: update-ref (-d <ref> | <ref> <value>)");
    if (remove_)
    {
        enforceGit(rest[0].startsWith("refs/"), "refusing to delete " ~ rest[0]);
        deleteRef(repo, rest[0]);
    }
    else
    {
        enforceGit(rest[0] == "HEAD" || rest[0].startsWith("refs/"), "not a ref: " ~ rest[0]);
        updateRef(repo, rest[0], revParse(repo, rest[1]));
    }
    return 0;
}

shared static this() { register("update-ref", "update-ref [-d] <ref> [<value>]", &cmdUpdateRef); }

int cmdSymbolicRef(string[] args)
{
    auto shortName = takeFlag(args, "--short");
    auto rest = operands(args);
    auto repo = openRepo();
    enforceGit(rest.length == 1 || rest.length == 2, "usage: symbolic-ref <name> [<ref>]");
    enforceGit(rest[0] == "HEAD", "only HEAD is supported");
    if (rest.length == 2)
    {
        enforceGit(rest[1].startsWith("refs/"), "refusing to point HEAD outside of refs/");
        setSymbolic(repo, rest[0], rest[1]);
        return 0;
    }
    auto target = symbolicTarget(repo, rest[0]);
    enforceGit(target !is null, "ref HEAD is not a symbolic ref");
    writeln(shortName ? target.chompPrefix("refs/heads/") : target);
    return 0;
}

shared static this() { register("symbolic-ref", "symbolic-ref [--short] HEAD [<ref>]", &cmdSymbolicRef); }

int cmdMergeBase(string[] args)
{
    auto rest = operands(args);
    enforceGit(rest.length == 2, "usage: merge-base <a> <b>");
    auto repo = openRepo();
    auto base = mergeBase(repo, resolveCommit(repo, rest[0]), resolveCommit(repo, rest[1]));
    if (base is null) return 1;
    writeln(base);
    return 0;
}

shared static this() { register("merge-base", "merge-base <a> <b>", &cmdMergeBase); }

int cmdCountObjects(string[] args)
{
    auto repo = openRepo();
    size_t loose, packed;
    foreach (e; dirEntries(buildPath(repo.gitDir, "objects"), SpanMode.depth))
        if (e.isFile && isHexId(baseName(dirName(e.name)) ~ baseName(e.name))) loose++;
    foreach (p; openPacks(repo.gitDir)) packed += p.count;
    writefln("%s loose objects, %s packed", loose, packed);
    return 0;
}

shared static this() { register("count-objects", "count-objects", &cmdCountObjects); }

int cmdConfig(string[] args)
{
    auto rest = operands(args);
    auto repo = openRepo();
    enforceGit(rest.length == 1 || rest.length == 2, "usage: config <key> [<value>]");
    if (rest.length == 2)
    {
        putConfig(repo, rest[0], rest[1]);
        return 0;
    }
    auto value = getConfig(repo, rest[0]);
    if (value is null) return 1;
    writeln(value);
    return 0;
}

shared static this() { register("config", "config <key> [<value>]", &cmdConfig); }
