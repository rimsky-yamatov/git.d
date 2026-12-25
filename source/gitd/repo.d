module gitd.repo;

import std.file, std.path, std.process, std.string;
import gitd.util, gitd.config;

/// A repository on disk.
struct Repo
{
    string workTree;
    string gitDir;
}
