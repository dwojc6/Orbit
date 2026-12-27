"""Loopback-only simulator services for Tools/test.sh."""
import asyncio
import itertools
import json
import os
import struct
import tempfile
from pathlib import Path
import re
import uuid

import asyncssh
from Crypto.Cipher import DES

ACCOUNT = "demo"
PASSWORD = os.environ["ORBIT_FIXTURE_PASSWORD"]
if not re.fullmatch(r"[a-f0-9]{8}", PASSWORD):
    raise SystemExit("Start the local fixture with Tools/test.sh")
WIDTH = 640
HEIGHT = 360 if os.getenv("ORBIT_FIXTURE_WIDE") == "1" else 400
# The two starting poses can run on distinct simulators without mixing input logs.
SSH_PORT, SCREEN_PORT = (12222, 15992) if os.getenv("ORBIT_DUO_POSE") == "open" else (12221, 15991)
connections = itertools.count(1)
CONSOLE_ID = str(uuid.uuid4())

class Host(asyncssh.SSHServer):
    def begin_auth(self, username):
        return True

    def connection_requested(self, dest_host, dest_port, orig_host, orig_port):
        return dest_host == "127.0.0.1" and dest_port == SCREEN_PORT

    def public_key_auth_supported(self):
        return True

    def validate_public_key(self, username, key):
        # Only the synthetic key account accepts an ephemeral public key.
        return username == "orbit-key-test" and key.get_algorithm() == "ssh-ed25519"

    def password_auth_supported(self):
        return True

    def validate_password(self, username, password):
        return username in (ACCOUNT, "bare", "orbit-key-test") and password == PASSWORD

# Fake workspace records only. Nothing received here is passed to a shell.
workspaces = {}
async def shell(process):
    stream = next(connections)
    command = process.command or ""
    target = re.search(r"orbit-[a-f0-9-]{36}", command)
    workspace = target.group(0) if target else None
    if not process.get_terminal_type():
        if 'lsappinfo front' in command:
            process.stdout.write("Xcode\n")
        elif command == "/usr/sbin/ioreg -a -n Root -d1 | /usr/bin/plutil -extract IOConsoleUsers json -o - -":
            process.stdout.write(json.dumps([{"CGSSessionUniqueSessionUUID": CONSOLE_ID,
                                              "kCGSSessionUserNameKey": ACCOUNT, "kCGSSessionOnConsoleKey": True,
                                              "kCGSessionLoginDoneKey": True, "CGSSessionScreenIsLocked": True}]))
        elif command == "/usr/bin/caffeinate -u -t 1":
            print("display wake acknowledged", flush=True)
        elif '.orbit-job-' in command and 'status.json' in command and 'new-session -d -s' not in command:
            pass
        elif 'orbit-metrics/1' in command:
            process.stdout.write(json.dumps({"cpu": 24.5, "ram": 6 * 2**30, "memory": 16 * 2**30,
                                             "disk": 160 * 2**30, "capacity": 512 * 2**30,
                                             "battery": 82, "source": "AC", "uptime": 240100}))
        elif 'tailscale status --json' in command:
            process.stdout.write(json.dumps({"BackendState":"Running","Self":{"HostName":"Studio","TailscaleIPs":["100.103.0.1"],"OS":"macOS","Online":True},
                "Peer":{"one":{"HostName":"ZGX7","DNSName":"zgx7.example.ts.net.","OS":"linux","TailscaleIPs":["100.103.0.2"],"Online":True},
                        "two":{"HostName":"ZGX8","OS":"linux","TailscaleIPs":["100.103.0.3"],"Online":False},
                        "three":{"HostName":"Duo","OS":"iOS","TailscaleIPs":["100.103.0.4"],"Online":True}}}))
        elif "orbit-device/1" in command:
            process.stdout.write("orbit-device/1\nmacOS\nfinder\nterminal\nsafari\nscreen\norbit-device/end\n")
        elif command.startswith("/bin/sh -c ") and "/usr/bin/open -b com.apple.finder" in command:
            print("finder request acknowledged", flush=True)
        elif "printf 'orbit/1" in command:
            if process.get_extra_info("username") == "bare":
                process.stdout.write("orbit/1\norbit/end\n")
            else:
                process.stdout.write("orbit/1\ntern\ntmux\nomp\n" +
                                     "".join("live " + name + "\n" for name in workspaces) + "orbit/end\n")
        elif "exec omp models --json --no-extensions" in command:
            process.stdout.write('{"models":[{"kind":"chat","name":"Studio model","provider":"fixture","selector":"fixture/studio"}]}\n')
        elif "new-session -d -s" in command and workspace:
            if workspace in workspaces:
                process.exit(1)
                return
            if "missing-folder" in command:
                process.exit(2)
                return
            workspaces[workspace] = "Oh My Pi" if "'tern' 'plain' 'omp'" in command else "Shell"
            print("workspace created", workspaces[workspace], flush=True)
        elif "open -b so.stencil.tern" in command and "tern new session" in command and "attach-session -t" in command and workspace in workspaces:
            print("desktop Tern handoff requested", flush=True)
        elif "open -b so.stencil.tern" in command and "tern new tab" in command and "-- 'omp'" in command:
            print("native Tern agent requested", flush=True)
        elif command.startswith("/usr/bin/open -b so.stencil.tern && exit 0"):
            print("desktop Tern requested", flush=True)
        else:
            process.exit(127)
            return
        process.exit(0)
        return
    if command:
        if "attach-session -t" not in command or workspace not in workspaces:
            process.exit(73)
            return
        print("workspace attached", workspaces[workspace], flush=True)
        process.stdout.write(f"\x1b[35m{workspaces[workspace]}\x1b[0m · attached\n")
    process.stdout.write("\x1b]7;file://studio/Users/demo/Projects/Orbit\x07"
                         "\x1b[1;36mOrbit\x1b[0m  ·  SSH test server\n\n"
                         "\x1b[34mDesktop    Documents    Downloads\x1b[0m\n")
    while True:
        process.stdout.write("\x1b[32mdemo@studio\x1b[0m \x1b[35m~\x1b[0m % ")
        while True:
            try:
                line = await process.stdin.readline()
                break
            except asyncssh.TerminalSizeChanged:
                print("resized", process.get_terminal_size(), flush=True)
        if not line or line.strip() == "exit":
            break
        if line.strip() == "fixture-network-drop" and workspace:
            process.channel.get_connection().abort()
            return
        if line.strip() == "end-workspace" and workspace:
            workspaces.pop(workspace, None)
            break
        if re.fullmatch(r"duo-(cover|open|book|laptop|refold)", line.strip()):
            # Report the synthetic marker and grid only, never terminal contents.
            width, height, *_ = process.get_terminal_size()
            kind = "Workspace" if workspace else "SSH"
            process.stdout.write(f"ack {line.strip()} {width}x{height}\n")
            print("Duo terminal", kind, stream, line.strip()[4:], width, height, flush=True)
        elif line.strip() == "fixture-change-folder":
            process.stdout.write("\x1b]7;file://studio/Users/demo/Source%20Code\x07")
        elif line.strip() == "size":
            w, h, *_ = process.get_terminal_size()
            process.stdout.write(f"PTY {w}x{h}\n")
            print("Keyboard fixture", stream, "size acknowledged", w, h, flush=True)
        else:
            process.stdout.write("echo " + line)
    process.exit(0)

def frame(clicked, keyed):
    # Solid color bars make channel order, row stride and partial frames obvious.
    colors = [(61, 76, 240), (48, 198, 240), (38, 225, 171), (255, 188, 95), (247, 112, 133)]
    if clicked:
        colors.reverse()
    row = b"".join(bytes((b, g, r, 0)) * (WIDTH // len(colors)) for r, g, b in colors)
    # Distinct corner markers make accidental cropping visible in the rendered app.
    edge = 20
    middle = row[edge * 4:-edge * 4]
    top = b"\xff\x00\xff\x00" * edge + middle + b"\x00\xff\x00\x00" * edge
    bottom = b"\x00\x00\xff\x00" * edge + middle + b"\xff\xff\x00\x00" * edge
    if keyed:
        bottom = b"\xff" * WIDTH * 4
    return top * edge + row * (HEIGHT - 2 * edge) + bottom * edge

async def rfb(reader, writer):
    stream = next(connections)
    read = reader.readexactly
    try:
        writer.write(b"RFB 003.008\n")
        await read(12)
        writer.write(bytes([1, 2]))
        if await read(1) != bytes([2]):
            return
        challenge = os.urandom(16)
        writer.write(challenge)
        key = bytes(int(f"{b:08b}"[::-1], 2) for b in PASSWORD.encode().ljust(8, b"\0"))
        if await read(16) != DES.new(key, DES.MODE_ECB).encrypt(challenge):
            writer.write(struct.pack(">II", 1, 6) + b"Denied")
            return
        writer.write(bytes(4))
        await read(1)
        pixel = struct.pack(">BBBBHHHBBBxxx", 32, 24, 0, 1, 255, 255, 255, 16, 8, 0)
        writer.write(struct.pack(">HH", WIDTH, HEIGHT) + pixel + struct.pack(">I", 6) + b"Studio")
        clicked = keyed = pending = False
        clicks = 0
        held = set()
        marker = None
        dirty = True
        while True:
            code = (await read(1))[0]
            if code == 0:
                await read(19)
            elif code == 2:
                await read(1)
                await read(int.from_bytes(await read(2)) * 4)
            elif code == 3:
                flags = await read(9)
                pending = True
                dirty |= not flags[0]
            elif code == 4:
                down, sym = struct.unpack(">BxxI", await read(7))
                # Log only known simulator markers.
                if sym in (0xffeb, 0xffe3, 0xffe1):
                    if down:
                        held.add(sym)
                    else:
                        held.discard(sym)
                        if not held: print("Controls", stream, "released", flush=True)
                if down:
                    if sym == 0xffc2 and not held:
                        print("Keyboard fixture", stream, "F5 acknowledged", flush=True)
                    if sym == 0x61 and held == {0xffeb}:
                        print("Keyboard fixture", stream, "select all acknowledged", flush=True)
                    if 0xffe3 in held and sym in range(0xff51,0xff55):
                        print("Controls", stream, ["left","mission","right","windows"][sym-0xff51], flush=True)
                    if 0xffeb in held:
                        if sym == 0xff09: print("Controls", stream, "back" if 0xffe1 in held else "next", flush=True)
                        if sym == 0xff1b: print("Controls", stream, "cancel", flush=True)
                        if sym == 0x20: print("Controls", stream, "spotlight", flush=True)
                    print("key down", flush=True)
                    if ord("0") <= sym <= ord("9"):
                        index = (sym - ord("1")) % 10
                        marker = ("Screen" if index < 5 else "Tern", ("cover", "open", "book", "laptop", "refold")[index % 5])
                    keyed = not keyed
                    dirty = True
                    if sym == 0xff1b and not held:  # simulate a server dropping the transport
                        return
            elif code == 5:
                mask, x, y = struct.unpack(">BHH", await read(5))
                if mask:
                    print("pointer down", mask, x, y, flush=True)
                    clicks += 1
                    clicked = not clicked
                    dirty = True
            elif code == 6:
                await read(3)
                await read(abs(int.from_bytes(await read(4), signed=True)))
            else:
                raise ValueError(f"Unexpected RFB message {code}")
            if pending and dirty:
                writer.write(struct.pack(">BBHHHHHi", 0, 0, 1, 0, 0, WIDTH, HEIGHT, 0))
                writer.write(frame(clicked, keyed))
                await writer.drain()
                if marker:
                    print("Duo screen", marker[0], stream, marker[1], clicks, flush=True)
                    clicks = 0
                    marker = None
                dirty = pending = False
    except (asyncio.IncompleteReadError, ConnectionError):
        pass
    finally:
        writer.close()

async def serve(root):
    # The temporary SFTP root contains synthetic data.
    async with await asyncssh.create_server(
        Host, "127.0.0.1", SSH_PORT, server_host_keys=[asyncssh.generate_private_key("ssh-ed25519")],
        process_factory=shell, sftp_factory=lambda channel: asyncssh.SFTPServer(channel, chroot=os.fsencode(root))
    ):
        async with await asyncio.start_server(rfb, "127.0.0.1", SCREEN_PORT) as server:
            print("Orbit fixtures listening on loopback", flush=True)
            await server.serve_forever()

async def main():
    with tempfile.TemporaryDirectory(prefix="orbit-fixture-") as folder:
        root = Path(folder)
        for name in ["Desktop", "Documents", "Downloads", "Projects", "Pictures", "Music", "Movies", "Public", ".config"]:
            (root / name).mkdir()
        code = root / "Projects"
        (code / "Orbit").mkdir()
        (code / "Hello.swift").write_text('import SwiftUI\n\nstruct Hello: View {\n    var body: some View {\n        Text("Hello, Orbit!")\n    }\n}\n')
        (code / f"OrbitDemo-{os.urandom(3).hex()}.swift").write_bytes((code / "Hello.swift").read_bytes())
        (code / "Setup Guide.md").write_text("# Orbit\nA test project.\n")
        (code / "settings.json").write_text('{"theme": "Pacific"}\n')
        (code / "Empty.txt").write_bytes(b"")
        folder = code / "Orbit" / f"Sources-{os.urandom(3).hex()}"
        folder.mkdir()
        (folder / "Module.swift").write_text("struct Module {}\n")
        (code / "Orbit" / "Main.swift").write_text("import Foundation\n")
        (code / "Orbit" / ".gitignore").write_text(".build/\n")
        (code / "Link").symlink_to("Orbit")
        (root / "Downloads" / "Sample.bin").write_bytes(bytes(range(256)) * 8193)
        await serve(root)

if __name__ == "__main__":
    asyncio.run(main())
