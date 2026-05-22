
/* -*- mode: js2; js2-basic-offset: 4; indent-tabs-mode: nil -*- */
/* exported init */

const { Clutter, Gio, GLib, GTop, Shell, St } = imports.gi;
const Signals = imports.signals;
const ExtensionUtils = imports.misc.extensionUtils;
const Main = imports.ui.main;
const Tweener = imports.ui.tweener;
const MessageList = imports.ui.messageList;
const Gettext = imports.gettext.domain('gnome-shell-extensions');
const ByteArray = imports.byteArray;
const _ = Gettext.gettext;

const UPDATE_INTERVAL = 1000;
const GRAPH_WIDTH = 50;
const GRAPH_HEIGHT = 22;

// ---- Base Indicator ----
const Indicator = class {
    constructor() {
        this._initValues();
        this._drawingArea = new St.DrawingArea();
        this._drawingArea.set_width(GRAPH_WIDTH);
        this._drawingArea.set_height(GRAPH_HEIGHT);
        this._drawingArea.connect('repaint', this._draw.bind(this));

        this.actor = new St.Bin({
            style_class: 'panel-button extension-systemMonitor-indicator-area',
            child: this._drawingArea,
            width: GRAPH_WIDTH,
            height: GRAPH_HEIGHT,
            reactive: true,
            track_hover: true,
            can_focus: true
        });

        this.actor.connect('notify::hover', () => { if (this.actor.hover) this._showTooltip(); else this._hideTooltip(); });
        this.actor.connect('button-release-event', () => {
            let app = Shell.AppSystem.get_default().lookup_app('gnome-system-monitor.desktop');
            if (app) app.open_new_window(-1);
            Main.overview.hide();
            Main.panel.closeCalendar();
        });

        this.actor.connect('destroy', this._onDestroy.bind(this));

        this._timeout = GLib.timeout_add(GLib.PRIORITY_DEFAULT, UPDATE_INTERVAL,
            () => { this._updateValues(); this._drawingArea.queue_repaint(); return GLib.SOURCE_CONTINUE; });
    }

    _onDestroy() { GLib.source_remove(this._timeout); }
    _initValues() {}
    _updateValues() {}

    _draw(area) {
        let [w, h] = area.get_surface_size();
        if (w <= 0 || h <= 0) return;
        let cr = area.get_context();
        let themeNode = this.actor.get_theme_node();

        // Background grid
        let gridColor = themeNode.get_color('-grid-color');
        let lines = 3;
        for (let i = 1; i <= lines; i++) {
            let y = Math.floor((h / (lines + 1)) * i) + 0.5;
            cr.moveTo(0, y); cr.lineTo(w, y);
        }
        Clutter.cairo_set_source_color(cr, gridColor);
        cr.setLineWidth(1); cr.setDash([3, 2], 0); cr.stroke();

        // Auto-scale: find max value in window
        let maxVal = 0.01; // avoid div by zero
        let vals = this._values || [];
        for (let k = 0; k < vals.length; k++) {
            if (vals[k] > maxVal) maxVal = vals[k];
        }
        // Round max up to nice number
        if (maxVal <= 1.0) maxVal = 1.0; // 0-100% for CPU/RAM
        else maxVal = Math.ceil(maxVal / 10) * 10;

        // Draw label in top-left
        if (this._label) {
            cr.save();
            let labelColor = themeNode.get_color('-grid-color');
            labelColor.alpha = 220;
            Clutter.cairo_set_source_color(cr, labelColor);
            cr.setFontSize(10);
            cr.moveTo(4, 11);
            cr.showText(this._label);
            cr.restore();
        }

        // Draw the line
        let lineColor = themeNode.get_color(this._lineColor || '-cpu-total-color');
        if (vals.length > 0) {
            cr.moveTo(0, h - (vals[0] / maxVal) * h);
            for (let k = 1; k < vals.length; k++) {
                cr.lineTo(k, h - (vals[k] / maxVal) * h);
            }
        }
        Clutter.cairo_set_source_color(cr, lineColor);
        cr.setLineWidth(1.5); cr.setDash([], 0); cr.stroke();
    }

    destroy() { this.actor.destroy(); }
    getLabelText() { return ''; }

    _showTooltip() {
        if (this._tooltip)
            return;
        this._tooltip = new St.Label({
            style_class: 'extension-systemMonitor-indicator-label',
            text: this.getLabelText()
        });
        Main.layoutManager.addChrome(this._tooltip);
        let [x, y] = this.actor.get_transformed_position();
        this._tooltip.set_position(x, y + 24);
        this._tooltip.show();
    }

    _hideTooltip() {
        if (this._tooltip) {
            this._tooltip.destroy();
            this._tooltip = null;
        }
    }
};

// ---- CPU Indicator ----
const CpuIndicator = class extends Indicator {
    _initValues() {
        this._prev = new GTop.glibtop_cpu;
        GTop.glibtop_get_cpu(this._prev);
        this._lineColor = '-cpu-total-color';
        this._label = 'C';
        this._values = [];
        this._cpuVal = 0;
    }
    _updateValues() {
        let cpu = new GTop.glibtop_cpu;
        GTop.glibtop_get_cpu(cpu);
        let total = cpu.total - this._prev.total;
        let idle = cpu.idle - this._prev.idle;
        let used = total > 0 ? (total - idle) / total : 0;
        this._values.push(used);
        if (this._values.length > GRAPH_WIDTH) this._values.shift();
        this._prev = cpu;
        this._cpuVal = Math.round(used * 100);
    }

    getLabelText() { return 'CPU ' + this._cpuVal + '%'; }
};

// ---- Memory Indicator (used %) ----
const MemIndicator = class extends Indicator {
    _initValues() {
        this._lineColor = '-mem-used-color';
        this._label = 'M';
        this._values = [];
        this._memUsed = 0;
        this._memTotal = 0;
    }
    _updateValues() {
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
    }

    getLabelText() { return 'RAM ' + this._memUsed + ' / ' + this._memTotal + ' MB (' + Math.round(this._memUsed / this._memTotal * 100) + '%)'; }
};

// ---- Network Indicator (KB/s, auto-scale) ----
const NetIndicator = class extends Indicator {
    _initValues() {
        this._prev = new GTop.glibtop_netload;
        this._iface = '';
        try {
            let dir = Gio.File.new_for_path('/sys/class/net');
            let enumerator = dir.enumerate_children('standard::name', Gio.FileQueryInfoFlags.NONE, null);
            let info;
            while ((info = enumerator.next_file(null))) {
                let name = info.get_name();
                if (name !== 'lo') { this._iface = name; break; }
            }
            enumerator.close(null);
        } catch(e) {}
        GTop.glibtop_get_netload(this._prev, this._iface);
        this._lineColor = '-net-color';
        this._label = 'N';
        this._values = [];
        this._netTotal = 0;
    }
    _updateValues() {
        let net = new GTop.glibtop_netload;
        GTop.glibtop_get_netload(net, this._iface);
        let dt = UPDATE_INTERVAL / 1000; // seconds between updates
        let rx = net.bytes_in - this._prev.bytes_in;
        let tx = net.bytes_out - this._prev.bytes_out;
        let kbps = (rx + tx) / 1024 / dt; // KB/s total
        this._values.push(kbps);
        if (this._values.length > GRAPH_WIDTH) this._values.shift();
        this._prev = net;
        this._netTotal = Math.round(kbps);
    }

    getLabelText() { return this._netTotal < 1024 ? 'Net ' + this._netTotal + ' KB/s' : 'Net ' + (this._netTotal / 1024).toFixed(1) + ' MB/s'; }
};

const DiskIndicator = class extends Indicator {
    _initValues() {
        this._label = 'D';
        this._lineColor = '-disk-color';
        this._values = [];
        this._prevRead = null;
        this._prevWrite = null;
    }

    _updateValues() {
        let totalReadSectors = 0;
        try {
            let file = Gio.File.new_for_path('/proc/diskstats');
            let [ok, contents] = file.load_contents(null);
            if (ok) {
                let text = ByteArray.toString(contents);
                let lines = text.split('\n');
                for (let i = 0; i < lines.length; i++) {
                    let parts = lines[i].trim().split(/\s+/);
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
                let match = text.match(/^Shmem:\s+(\d+)/m);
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
    }

    getLabelText() {
        let r = this._diskRead || 0;
        let w = this._diskWrite || 0;
        let rs = r < 1024 ? r + ' KB/s' : (r / 1024).toFixed(1) + ' MB/s';
        let ws = w < 1024 ? w + ' KB/s' : (w / 1024).toFixed(1) + ' MB/s';
        return 'Disk R:' + rs + ' W:' + ws;
    }
};

Signals.addSignalMethods(Indicator.prototype);

const INDICATORS = [CpuIndicator, MemIndicator, NetIndicator, DiskIndicator];

class Extension {
    constructor() { ExtensionUtils.initTranslations(); }

    enable() {
        this._indicators = [];
        for (let i = 0; i < INDICATORS.length; i++) {
            let indicator = new (INDICATORS[i])();
            Main.panel._rightBox.insert_child_at_index(indicator.actor, i);
            this._indicators.push(indicator);
        }
    }

    disable() {
        this._indicators.forEach(i => i.destroy());
        this._indicators = [];
    }
}

function init() { return new Extension(); }
