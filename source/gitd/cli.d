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

/// Runs the requested command and maps errors to exit status 128.
int dispatch(string[] args)
{
    try
    {
        while (args.length >= 2 && args[0] == "-C")
        {
            import std.file : chdir;
            chdir(args[1]);
            args = args[2 .. $];
        }
        auto name = args.length ? args[0] : "help";
        if (name == "--version") name = "version";
        if (name == "--help" || name == "-h") name = "help";
        auto command = name in commands;
        enforceGit(command !is null, "'" ~ name ~ "' is not a gitd command");
        return command.run(args.length ? args[1 .. $] : null);
    }
    catch (GitError e)
    {
        stderr.writeln("fatal: ", e.msg);
        return 128;
    }
    catch (Exception e)
    {
        stderr.writeln("fatal: ", e.msg);
        return 128;
    }
}

/// Removes any of the names from args (before "--") and reports whether one was there.
bool takeFlag(ref string[] args, string[] names...)
{
    bool found;
    for (size_t i; i < args.length && args[i] != "--";)
    {
        if (names.canFind(args[i]))
        {
            found = true;
            args = args[0 .. i] ~ args[i + 1 .. $];
        }
        else i++;
    }
    return found;
}

/// Removes "name value" pairs and returns all values.
string[] takeValues(ref string[] args, string name)
{
    string[] values;
    for (size_t i; i < args.length && args[i] != "--";)
    {
        if (args[i] == name)
        {
            enforceGit(i + 1 < args.length, "option " ~ name ~ " requires a value");
            values ~= args[i + 1];
            args = args[0 .. i] ~ args[i + 2 .. $];
        }
        else i++;
    }
    return values;
}

/// Fails on leftover options and drops the "--" separator.
string[] operands(string[] args)
{
    string[] r;
    foreach (i, a; args)
    {
        if (a == "--") return r ~ args[i + 1 .. $];
        enforceGit(a.length < 2 || a[0] != '-', "unknown option: " ~ a);
        r ~= a;
    }
    return r;
}

/// Path relative to the work tree; "" means the whole tree.
string repoPath(Repo r, string arg)
{
    auto rel = relativePath(buildNormalizedPath(absolutePath(arg)), r.workTree);
    if (rel == ".") return "";
    enforceGit(rel != ".." && !rel.startsWith("../"), arg ~ " is outside repository");
    return rel;
}

/// True when path is spec itself or lies below it.
bool underSpec(string path, string spec)
{
    return spec == "" || path == spec || path.startsWith(spec ~ "/");
}

unittest
{
    auto a = ["-f", "x", "-m", "hi", "--", "-f"];
    assert(takeFlag(a, "-f"));
    assert(takeValues(a, "-m") == ["hi"]);
    assert(operands(a) == ["x", "-f"]);
}
