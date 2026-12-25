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
