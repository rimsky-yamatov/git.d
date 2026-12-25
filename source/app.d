import gitd.cli;

int main(string[] args)
{
    return dispatch(args[1 .. $]);
}
