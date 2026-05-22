#!/usr/bin/env python3
"""Fix MemIndicator: use (total-free-buffer-cached) instead of used which includes buffers/cache"""
import pty, os, fcntl, termios, time, select, base64, sys

IP = sys.argv[1] if len(sys.argv) > 1 else '192.168.88.143'

fix = r"""path='/usr/share/gnome-shell/extensions/systemMonitor@gnome-shell-extensions.gcampax.github.com/extension.js'
with open(path) as f: js=f.read()

old = "    _updateValues() {\n        let mem = new GTop.glibtop_mem;\n        GTop.glibtop_get_mem(mem);\n        let used = mem.total > 0 ? mem.used / mem.total : 0;\n        this._values.push(used);\n        if (this._values.length > GRAPH_WIDTH) this._values.shift();\n        this._memUsed = Math.round(mem.used / 1024 / 1024);\n        this._memTotal = Math.round(mem.total / 1024 / 1024);\n    }"

old2 = "    _updateValues() {\n        let mem = new GTop.glibtop_mem;\n        GTop.glibtop_get_mem(mem);\n        let realUsed = mem.total - mem.free - mem.buffer - mem.cached;\n        let used = mem.total > 0 ? Math.max(0, realUsed) / mem.total : 0;\n        this._values.push(used);\n        if (this._values.length > GRAPH_WIDTH) this._values.shift();\n        this._memUsed = Math.round(Math.max(0, realUsed) / 1024 / 1024);\n        this._memTotal = Math.round(mem.total / 1024 / 1024);\n    }"

new = '''    _updateValues() {
        let mem = new GTop.glibtop_mem;
        GTop.glibtop_get_mem(mem);
        let realUsed = mem.total - mem.free - mem.buffer - mem.cached;
        try {
            let file = Gio.File.new_for_path('/proc/meminfo');
            let [ok, contents] = file.load_contents(null);
            if (ok) {
                let text = ByteArray.toString(contents);
                let totalMatch = text.match(/^MemTotal:\s+(\d+)/m);
                let availMatch = text.match(/^MemAvailable:\s+(\d+)/m);
                if (totalMatch && availMatch) {
                    let totalKB = parseInt(totalMatch[1]);
                    let availKB = parseInt(availMatch[1]);
                    realUsed = (totalKB - availKB) * 1024;
                }
            }
        } catch(e) {}
        let used = mem.total > 0 ? Math.max(0, realUsed) / mem.total : 0;
        this._values.push(used);
        if (this._values.length > GRAPH_WIDTH) this._values.shift();
        this._memUsed = Math.round(Math.max(0, realUsed) / 1024 / 1024);
        this._memTotal = Math.round(mem.total / 1024 / 1024);
    }'''

if old in js:
    js = js.replace(old, new)
    print('MemIndicator: FIXED (from original)')
elif old2 in js:
    js = js.replace(old2, new)
    print('MemIndicator: FIXED (from v2)')
else:
    print('MemIndicator: PATTERN NOT FOUND')
    import re
    idx = js.find('MemIndicator')
    if idx >= 0:
        chunk = js[idx:idx+800]
        uv = chunk.find('_updateValues')
        if uv >= 0:
            print('Current _updateValues:')
            print(chunk[uv:uv+400])

with open(path,'w') as f: f.write(js)
print('DONE')"""

b64 = base64.b64encode(fix.encode()).decode()
cmd = f"echo '{b64}' | base64 -d | sudo python3"

master_fd, slave_fd = pty.openpty()
pid = os.fork()
if pid == 0:
    os.close(master_fd); os.setsid()
    fcntl.ioctl(slave_fd, termios.TIOCSCTTY, 0)
    os.dup2(slave_fd, 0); os.dup2(slave_fd, 1); os.dup2(slave_fd, 2)
    os.close(slave_fd)
    os.execvp('ssh', ['ssh', '-o', 'StrictHostKeyChecking=no', '-o', 'UserKnownHostsFile=/dev/null', '-tt', f'liveuser@{IP}', cmd])

os.close(slave_fd)
buf = b''; pw_count = 0; dl = time.time() + 20
while time.time() < dl:
    r, _, _ = select.select([master_fd], [], [], 0.5)
    if r:
        try:
            data = os.read(master_fd, 4096)
            if not data: break
            buf += data
            decoded = buf.decode('utf-8', errors='replace')
            if ('assword' in decoded or 'Mot de passe' in decoded) and pw_count < 5:
                os.write(master_fd, b'azerty\n'); pw_count += 1; time.sleep(0.4); buf = b''
        except: break
    cpid, st = os.waitpid(pid, os.WNOHANG)
    if cpid == pid: break
while True:
    r, _, _ = select.select([master_fd], [], [], 0.3)
    if r:
        try:
            data = os.read(master_fd, 4096)
            if not data: break
            buf += data
        except: break
    else: break
os.close(master_fd)
print(buf.decode('utf-8', errors='replace'))
