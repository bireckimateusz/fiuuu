"""SFTP server for the tests, in one folder. Prints the port once it listens.

usage: sftp_server.py ROOT HOST_KEY MODE
modes: password, interactive
"""
import asyncio
import sys

import asyncssh

root, host_key, mode = sys.argv[1:4]


class Server(asyncssh.SSHServer):
    def begin_auth(self, username):
        return True

    def password_auth_supported(self):
        return mode == "password"

    def validate_password(self, username, password):
        return username == "anna" and password == "tajne hasło"

    def kbdint_auth_supported(self):
        return mode == "interactive"

    def get_kbdint_challenge(self, username, lang, submethods):
        return "", "", "", [("Password: ", False)]

    def validate_kbdint_response(self, username, responses):
        return username == "anna" and list(responses) == ["tajne hasło"]


async def main():
    server = await asyncssh.listen(
        "127.0.0.1",
        0,
        server_factory=Server,
        server_host_keys=[host_key],
        sftp_factory=lambda chan: asyncssh.SFTPServer(chan, chroot=root.encode()),
        allow_scp=False,
    )
    print(server.get_port(), flush=True)
    await server.wait_closed()


asyncio.run(main())
