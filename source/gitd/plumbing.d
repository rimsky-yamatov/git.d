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
