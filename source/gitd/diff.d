module gitd.diff;

import std.algorithm, std.array, std.format, std.string;

/// Splits into lines that keep their newline.
string[] splitKeep(string s)
{
    string[] r;
    size_t start;
    foreach (i, char c; s)
        if (c == '\n') { r ~= s[start .. i + 1]; start = i + 1; }
    if (start < s.length) r ~= s[start .. $];
    return r;
}
