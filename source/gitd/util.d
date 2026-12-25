module gitd.util;

import std.algorithm, std.array, std.conv, std.string, std.path;
import std.file;

/// Error reported to the user as "fatal: ...".
class GitError : Exception
{
    this(string msg) { super(msg); }
}
