module gitd.ignore;

import std.algorithm, std.array, std.path, std.string;
import gitd.util;

/// One line of a .gitignore file.
struct Pattern
{
    string glob;
    string base;
    bool negated;
    bool dirOnly;
    bool anchored;
}

/// Parses the patterns of a file located in directory base ("" or "a/b/").
Pattern[] parseIgnore(string text, string base = "")
{
    Pattern[] result;
    foreach (line; text.splitLines)
    {
        auto s = line.stripRight;
        if (s.length == 0 || s[0] == '#') continue;
        Pattern p;
        p.base = base;
        if (s[0] == '!') { p.negated = true; s = s[1 .. $]; }
        if (s.endsWith("/")) { p.dirOnly = true; s = s[0 .. $ - 1]; }
        p.anchored = s.indexOf('/') >= 0;
        if (s.startsWith("/")) s = s[1 .. $];
        p.glob = s;
        if (s.length) result ~= p;
    }
    return result;
}

/// Handles the inside of [abc], [a-z] and [!x].
bool matchClass(string set, char c)
{
    bool negate = set.length && (set[0] == '!' || set[0] == '^');
    if (negate) set = set[1 .. $];
    bool hit;
    for (size_t i; i < set.length; i++)
    {
        if (i + 2 < set.length && set[i + 1] == '-')
        {
            hit |= c >= set[i] && c <= set[i + 2];
            i += 2;
        }
        else hit |= set[i] == c;
    }
    return hit != negate;
}
