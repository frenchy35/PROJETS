#!/usr/bin/env python3
"""DiskIndicator hybrid: diskstats for reads, Shmem delta for writes"""
import pty, os, fcntl, termios, time, select, base64

fix_script = r"""import re
path='/usr/share/gnome-shell/extensions/systemMonitor@gnome-shell-extensions.gcampax.github.com/extension.js'
with open(path) as f: js=f.read()

# Replace _updateValues with hybrid approach
old_update = '''    _updateValues() {
        let shmemKB = 0;
        try {
            let file = Gio.File.new_for_path('/proc/meminfo');
            let [ok, contents] = file.load_contents(null);
            if (ok) {
                let text = ByteArray.toString(contents);
                let match = text.match(/^Shmem:\s+(\d+)/m);
                if (match)
                    shmemKB = parseInt(match[1]) || 0;
            }
        } catch(e) {}

        let deltaKB = 0;
        if (this._prevRead !== null)
            deltaKB = Math.max(0, shmemKB - this._prevRead);

        this._prevRead = shmemKB;
        this._diskRead = deltaKB;
        this._diskWrite = 0;
        this._values.push(deltaKB > 0 ? deltaKB : 0);
        if (this._values.length > GRAPH_WIDTH) this._values.shift();
    }'''

new_update = '''    _updateValues() {
        let totalReadSectors = 0;
        try {
            let file = Gio.File.new_for_path('/proc/diskstats');
            let [ok, contents] = file.load_contents(null);
            if (ok) {
                let text = ByteArray.toString(contents);
                let lines = text.split('\\n');
                for (let i = 0; i < lines.length; i++) {
                    let parts = lines[i].trim().split(/\\s+/);
                    if (parts.length < 14) continue;
                    let name = parts[2];
                    if (name.startsWith('ram') || name.startsWith('zram'))
                        continue;
                    totalReadSectors += parseInt(parts[5]) || 0;
                }
            }
        } catch(e) {}

        let shmemKB = 0;
        try {
            let file = Gio.File.new_for_path('/proc/meminfo');
            let [ok, contents] = file.load_contents(null);
            if (ok) {
                let text = ByteArray.toString(contents);
                let match = text.match(/^Shmem:\\s+(\\d+)/m);
                if (match)
                    shmemKB = parseInt(match[1]) || 0;
            }
        } catch(e) {}

        let readKB = 0, writeKB = 0;
        if (this._prevRead !== null) {
            readKB = Math.round((totalReadSectors - this._prevRead) * 512 / 1024);
            writeKB = Math.max(0, shmemKB - this._prevWrite);
            let totalKB = readKB + writeKB;
            this._diskRead = readKB;
            this._diskWrite = writeKB;
            this._values.push(totalKB > 0 ? totalKB : 0);
            if (this._values.length > GRAPH_WIDTH) this._values.shift();
        }
        this._prevRead = totalReadSectors;
        this._prevWrite = shmemKB;
    }'''

js = js.replace(old_update, new_update)

# Update getLabelText to show separate R/W
old_label = '''    getLabelText() {
        let s = this._diskRead || 0;
        let ss = s < 1024 ? s + ' KB/s' : (s / 1024).toFixed(1) + ' MB/s';
        return 'Shmem ' + ss;
    }'''

new_label = '''    getLabelText() {
        let r = this._diskRead || 0;
        let w = this._diskWrite || 0;
        let rs = r < 1024 ? r + ' KB/s' : (r / 1024).toFixed(1) + ' MB/s';
        let ws = w < 1024 ? w + ' KB/s' : (w / 1024).toFixed(1) + ' MB/s';
        return 'Disk R:' + rs + ' W:' + ws;
    }'''

js = js.replace(old_label, new_label)

with open(path,'w') as f: f.write(js)
print('HYBRID_OK')
"""

b64 = base64.b64encode(fix_script.encode()).decode()
cmd = f"echo '{b64}' | base64 -d | sudo python3"

master_fd, slave_fd = pty.openpty()
pid = os.fork()
if pid == 0:
    os.close(master_fd); os.setsid()
    fcntl.ioctl(slave_fd, termios.TIOCSCTTY, 0)
    os.dup2(slave_fd, 0); os.dup2(slave_fd, 1); os.dup2(slave_fd, 2)
    os.close(slave_fd)
    os.execvp('ssh', ['ssh', '-o', 'StrictHostKeyChecking=no', '-o', 'UserKnownHostsFile=/dev/null', '-tt', 'liveuser@192.168.88.141', cmd])

os.close(slave_fd)
buf = b''; pw = 0; dl = time.time() + 30
while time.time() < dl:
    r, _, _ = select.select([master_fd], [], [], 0.5)
    if r:
        try:
            data = os.read(master_fd, 4096)
            if not data: break
            buf += data
            decoded = buf.decode('utf-8', errors='replace')
            if ('password' in decoded or 'Mot de passe' in decoded) and pw < 5:
                os.write(master_fd, b'azerty\n'); pw += 1; time.sleep(0.3); buf = b''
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
