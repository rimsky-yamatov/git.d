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
