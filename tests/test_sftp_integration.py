"""Test the actual distro rclone SFTP transport without SSH or FUSE."""
import os
import socket
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib/hive"))
from file_share import sftp_command, sftp_environment


def u32(n):
    return struct.pack(">I", n)


def string(value):
    if isinstance(value, str):
        value = value.encode()
    return u32(len(value)) + value


def receive(sock, length):
    data = bytearray()
    while len(data) < length:
        chunk = sock.recv(length - len(data))
        if not chunk:
            raise EOFError("rclone closed the SFTP stream")
        data.extend(chunk)
    return bytes(data)


def packet(sock, kind, body):
    sock.sendall(u32(len(body) + 1) + bytes([kind]) + body)
    length = struct.unpack(">I", receive(sock, 4))[0]
    assert 1 <= length <= 1024 * 1024, length
    data = receive(sock, length)
    return data[0], data[1:]


def request(sock, kind, ident, body):
    code, response = packet(sock, kind, u32(ident) + body)
    assert response[:4] == u32(ident), (code, response)
    return code, response[4:]


def read_file(sock, name, expected, ident):
    code, handle = request(sock, 3, ident, string(name) + u32(1) + u32(0))
    assert code == 102, (name, code, handle)
    code, data = request(sock, 5, ident + 1, handle + struct.pack(">Q", 0) + u32(4096))
    assert code == 103 and data == string(expected), (name, code, data)
    code, status = request(sock, 4, ident + 2, handle)
    assert code == 101 and status[:4] == u32(0)


with tempfile.TemporaryDirectory() as tmp:
    directory = Path(tmp) / "source folder's files"
    directory.mkdir()
    (directory / "a.png").write_bytes(b"first")
    (directory / "neighbor.png").write_bytes(b"second")
    outside = Path(tmp) / "outside"
    outside.write_bytes(b"must not be shared")
    (directory / "outside-link").symlink_to(outside)
    with tempfile.TemporaryFile() as log:
        client, server = socket.socketpair()
        client.settimeout(10)
        process = subprocess.Popen(sftp_command(str(directory)), stdin=server, stdout=server,
                                   stderr=log, env=sftp_environment())
        server.close()
        try:
            kind, response = packet(client, 1, u32(3))
            assert kind == 2 and response[:4] == u32(3)
            read_file(client, "/a.png", b"first", 1)
            read_file(client, "/neighbor.png", b"second", 4)
            # Attempts to create files and to read outside the directory fail.
            code, status = request(client, 3, 7, string("/new") + u32(26) + u32(0))
            assert code == 101 and status[:4] != u32(0)
            for ident, name in [(8, "/outside-link"), (9, "/../outside")]:
                code, status = request(client, 3, ident, string(name) + u32(1) + u32(0))
                assert code == 101 and status[:4] != u32(0), (name, code, status)
        except Exception:
            log.seek(0)
            print(log.read().decode(errors="replace"), file=sys.stderr)
            raise
        finally:
            client.close()
            if process.poll() is None:
                process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
    assert not (directory / "new").exists()
print("Packaged rclone SFTP integration checks passed.")
