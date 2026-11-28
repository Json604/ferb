"""A throwaway certificate authority and a server certificate for the relay's HTTPS listener on 127.0.0.1.

Codex requires an HTTPS backend origin, so the trial relay serves Codex over TLS with a certificate signed by a CA
that exists only for one trial and is trusted only by the Codex program the runner starts
(`CODEX_CA_CERTIFICATE=<ca_cert>`). Nothing is added to any system or user trust store.

`make(folder)` returns `{"ca_cert", "server_cert", "server_key"}` (absolute paths) and builds them with
`/usr/bin/openssl` (LibreSSL on macOS; only flags LibreSSL 3.3 supports: `ecparam`, `req -x509 -config -extensions`,
`req -new`, `x509 -req -extfile -extensions -set_serial`).

What rustls/webpki (Codex's TLS) requires, and how it is met:
- version 3 certificates: both certificates carry extensions, which makes them v3 (checked by the tests);
- the CA is a CA: `basicConstraints=critical,CA:TRUE` and `keyUsage=critical,keyCertSign,cRLSign`;
- the server certificate is not a CA (webpki rejects a CA used as an end entity): `basicConstraints=critical,CA:FALSE`;
- the name is in the subjectAltName (webpki ignores the common name): `IP:127.0.0.1, DNS:localhost`;
- `extendedKeyUsage=serverAuth`, `keyUsage=critical,digitalSignature`, subject and authority key identifiers;
- keys are ECDSA P-256 with SHA-256 signatures, valid for 7 days.

Secrecy: the folder is created owner-only (0700) and every key file is 0600 (the process umask is set to 077 while
openssl runs). The CA's private key is deleted right after the server certificate is signed, so nothing can sign
another certificate under this CA afterwards. The private keys are never printed; openssl's output is captured and
only its exit status is reported.
"""

import os
import secrets
import subprocess

OPENSSL = "/usr/bin/openssl"
DAYS = "7"

_CONFIG = """\
[req]
distinguished_name = dn
prompt = no
[dn]
CN = {cn}
[v3_ca]
basicConstraints = critical,CA:TRUE
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
[v3_server]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = serverAuth
subjectAltName = IP:127.0.0.1,DNS:localhost
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid
"""


def _run(args):
    done = subprocess.run([OPENSSL] + args, capture_output=True)
    if done.returncode != 0:
        # The command name and status only: openssl's own output is not echoed.
        raise RuntimeError(f"openssl {args[0]} failed with status {done.returncode}")


def make(folder):
    """Build the CA and the 127.0.0.1 server certificate in `folder` (created 0700); return their paths."""
    folder = os.path.abspath(folder)
    os.makedirs(folder, mode=0o700, exist_ok=True)
    os.chmod(folder, 0o700)
    ca_key = os.path.join(folder, "ca.key")
    ca_cert = os.path.join(folder, "ca.pem")
    server_key = os.path.join(folder, "server.key")
    server_csr = os.path.join(folder, "server.csr")
    server_cert = os.path.join(folder, "server.pem")
    ca_cnf = os.path.join(folder, "ca.cnf")
    server_cnf = os.path.join(folder, "server.cnf")
    old = os.umask(0o077)
    try:
        with open(ca_cnf, "w") as f:
            f.write(_CONFIG.format(cn="FERB trial CA " + secrets.token_hex(4)))
        with open(server_cnf, "w") as f:
            f.write(_CONFIG.format(cn="127.0.0.1"))
        _run(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", ca_key])
        _run(["req", "-x509", "-new", "-key", ca_key, "-sha256", "-days", DAYS, "-config", ca_cnf,
              "-extensions", "v3_ca", "-set_serial", "0x" + secrets.token_hex(8), "-out", ca_cert])
        _run(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", server_key])
        _run(["req", "-new", "-key", server_key, "-sha256", "-config", server_cnf, "-out", server_csr])
        _run(["x509", "-req", "-in", server_csr, "-CA", ca_cert, "-CAkey", ca_key, "-sha256", "-days", DAYS,
              "-set_serial", "0x" + secrets.token_hex(8), "-extfile", server_cnf, "-extensions", "v3_server",
              "-out", server_cert])
    finally:
        os.umask(old)
        for leftover in (ca_key, server_csr, ca_cnf, server_cnf):
            try:
                os.remove(leftover)
            except FileNotFoundError:
                pass
    os.chmod(server_key, 0o600)
    for cert in (ca_cert, server_cert):
        os.chmod(cert, 0o644)
    return {"ca_cert": ca_cert, "server_cert": server_cert, "server_key": server_key}
