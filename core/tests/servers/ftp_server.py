"""FTP and FTPS server for the tests. Prints the port once it listens.

usage: ftp_server.py ROOT MODE [CERT]
modes: plain, explicit, implicit, slow, list-only
"""
import sys
import time

from pyftpdlib.authorizers import DummyAuthorizer
from pyftpdlib.handlers import FTPHandler, TLS_DTPHandler, TLS_FTPHandler
from pyftpdlib.servers import ThreadedFTPServer

root, mode = sys.argv[1], sys.argv[2]
authorizer = DummyAuthorizer()
authorizer.add_user("anna", "tajne hasło", root, perm="elradfmwMT")
authorizer.add_user("agency", "secret", root, perm="elw")


class Plain(FTPHandler):
    pass


class ListOnly(FTPHandler):
    """An old server: no machine listings, no SIZE, no UTF8, no times."""

    proto_cmds = {
        name: info
        for name, info in FTPHandler.proto_cmds.items()
        if name not in {"MLSD", "MLST", "SIZE", "MDTM", "MFMT", "OPTS", "FEAT", "EPSV"}
    }


class Explicit(TLS_FTPHandler):
    tls_control_required = True
    tls_data_required = True


class Implicit(Explicit):
    def handle(self):
        self.secure_connection(self.ssl_context)

    def handle_ssl_established(self):
        FTPHandler.handle(self)

    def ftp_AUTH(self, line):
        self.respond("502 not here")


class SlowData(TLS_DTPHandler):
    """Sends its session tickets only after the client has written the whole file."""

    def _do_ssl_handshake(self):
        time.sleep(0.2)
        super()._do_ssl_handshake()


class Slow(Explicit):
    dtp_handler = SlowData


handler = {"plain": Plain, "explicit": Explicit, "implicit": Implicit, "slow": Slow, "list-only": ListOnly}[mode]
if len(sys.argv) > 3:
    handler.certfile = sys.argv[3]
handler.authorizer = authorizer
handler.auth_failed_timeout = 0
server = ThreadedFTPServer(("127.0.0.1", 0), handler)
print(server.socket.getsockname()[1], flush=True)
server.serve_forever()
