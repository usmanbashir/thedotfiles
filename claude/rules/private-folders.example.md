# Private folders

- **Never access `~/path/to/private-folder`.** Don't read, list, search or run `git` in it, and don't run any command or script that touches it, by any path that reaches it. Leave it out of every sweep of the folder above it (`find ~/path/to -path ~/path/to/private-folder -prune -o …`).
- **The same goes for every copy of it, on every machine:** clones, mirrors, backups and servers.
- If something you build should write there, make the path a setting the user fills in, and test against a scratch file.
