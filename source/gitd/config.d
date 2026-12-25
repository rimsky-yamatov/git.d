module gitd.config;

import std.algorithm, std.array, std.string;
import gitd.util;

/// One "section.subsection.key = value" setting.
struct Entry
{
    string key;
    string value;
}
