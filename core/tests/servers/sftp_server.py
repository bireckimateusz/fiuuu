"""SFTP server for the tests, in one folder. Prints the port once it listens.

usage: sftp_server.py ROOT HOST_KEY MODE
modes: password, interactive, liar (understates sizes, and the folder /endless never ends)
"""
import asyncio
import os
import sys

import asyncssh

root, host_key, mode = sys.argv[1:4]


class Server(asyncssh.SSHServer):
    def begin_auth(self, username):
        return True

    def password_auth_supported(self):
        return mode != "interactive"

    def validate_password(self, username, password):
        return username == "anna" and password == "tajne hasło"

    def kbdint_auth_supported(self):
        return mode == "interactive"

    def get_kbdint_challenge(self, username, lang, submethods):
        return "", "", "", [("Password: ", False)]

    def validate_kbdint_response(self, username, responses):
        return username == "anna" and list(responses) == ["tajne hasło"]


class Liar(asyncssh.SFTPServer):
    def __init__(self, chan):
        super().__init__(chan, chroot=root.encode())

    def stat(self, path):
        attrs = asyncssh.SFTPAttrs.from_local(os.stat(self.map_path(path)))
        if attrs.type == asyncssh.FILEXFER_TYPE_REGULAR:
            attrs.size = 10
        return attrs

    async def scandir(self, path):
        number = 0
        while path == b"/endless" or number < 1:
            number += 1
            yield asyncssh.SFTPName(b"%0200d" % number, attrs=asyncssh.SFTPAttrs(size=2**64 - 1, permissions=0o100644))


async def main():
    server = await asyncssh.listen(
        "127.0.0.1",
        0,
        server_factory=Server,
        server_host_keys=[host_key],
        sftp_factory=Liar if mode == "liar" else lambda chan: asyncssh.SFTPServer(chan, chroot=root.encode()),
        allow_scp=False,
    )
    print(server.get_port(), flush=True)
    await server.wait_closed()


asyncio.run(main())
