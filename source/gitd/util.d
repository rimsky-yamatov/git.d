module gitd.util;

import std.algorithm, std.array, std.conv, std.string, std.path;
import std.file;

/// Error reported to the user as "fatal: ...".
class GitError : Exception
{
    this(string msg) { super(msg); }
}

/// Throws GitError when the condition is false.
void enforceGit(bool cond, lazy string msg)
{
    if (!cond) throw new GitError(msg);
}
