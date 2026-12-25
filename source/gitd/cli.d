module gitd.cli;

import std.algorithm, std.array, std.path, std.string, std.stdio;
import gitd.util, gitd.repo;

/// A subcommand.
struct Command
{
    string usage;
    int function(string[]) run;
}

Command[string] commands;

/// Called from module constructors.
void register(string name, string usage, int function(string[]) run)
{
    commands[name] = Command(usage, run);
}
