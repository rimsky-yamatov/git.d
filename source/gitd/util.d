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

/// Lower-case hexadecimal form of raw bytes.
string toHex(const(ubyte)[] bytes)
{
    static immutable digits = "0123456789abcdef";
    auto r = new char[bytes.length * 2];
    foreach (i, b; bytes)
    {
        r[i * 2] = digits[b >> 4];
        r[i * 2 + 1] = digits[b & 15];
    }
    return r.idup;
}
