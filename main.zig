const std = @import("std");
const posix = std.os.linux;
const mem = std.mem;
const fmt = std.fmt;

const BUFFER_SIZE = 4096;
const MAX_LINKS = 64;
const MAX_TITLE = 256;

var screen_buffer: [256][80]u8 = undefined;
var screen_y: usize = 0;
var screen_x: usize = 0;

const Link = struct {
    url: [128]u8,
    text: [128]u8,
    selected: bool,
};

var links: [MAX_LINKS]Link = undefined;
var link_count: usize = 0;
var current_selection: usize = 0;
var current_url: [128]u8 = "http://localhost/";
var history: [16][128]u8 = undefined;
var history_pos: usize = 0;

const Color = enum {
    black,
    blue,
    green,
    cyan,
    red,
    magenta,
    brown,
    light_grey,
    dark_grey,
    light_blue,
    light_green,
    light_cyan,
    light_red,
    light_magenta,
    light_brown,
    white,
};

fn outb(port: u16, value: u8) void {
    asm volatile ("outb %0, %1" : : "a"(value), "Nd"(port));
}

fn inb(port: u16) u8 {
    var value: u8 = undefined;
    asm volatile ("inb %1, %0" : "=a"(value) : "Nd"(port));
    return value;
}

fn setVgaColor(fg: Color, bg: Color) u8 {
    return @intFromEnum(bg) << 4 | @intFromEnum(fg);
}

fn writeVgaChar(c: u8, attr: u8) void {
    const ptr = @as(*u16, @ptrFromInt(0xB8000 + (screen_y * 80 + screen_x) * 2));
    ptr.* = @as(u16, attr) | (@as(u16, c) << 8);
    screen_x += 1;
    if (screen_x >= 80) {
        screen_x = 0;
        screen_y += 1;
    }
}

fn clearScreen() void {
    const ptr = @as(*[256 * 80]u16, @ptrFromInt(0xB8000));
    var i: usize = 0;
    while (i < 256 * 80) : (i += 1) {
        ptr[i] = @as(u16, setVgaColor(.light_grey, .black)) | (' ' << 8);
    }
    screen_x = 0;
    screen_y = 0;
}

fn printString(s: []const u8, fg: Color, bg: Color) void {
    const attr = setVgaColor(fg, bg);
    for (s) |c| {
        if (c == '\n') {
            screen_x = 0;
            screen_y += 1;
        } else if (c == '\r') {
            screen_x = 0;
        } else if (screen_y < 25) {
            writeVgaChar(c, attr);
        }
    }
}

fn printCentered(s: []const u8, fg: Color, bg: Color) void {
    const offset = (80 - s.len) / 2;
    var i: usize = 0;
    while (i < offset) : (i += 1) {
        writeVgaChar(' ', setVgaColor(fg, bg));
    }
    printString(s, fg, bg);
    screen_x = 0;
    screen_y += 1;
}

fn readKey() ?u8 {
    if (inb(0x64) & 1 != 0) {
        return inb(0x60);
    }
    return null;
}

fn fetchPage(url: []const u8) []const u8 {
    _ = url;
    return "<html><body><h1>Welcome to EnochBrowse</h1><p>This is a simple text-based web browser for EnochOS.</p><p>Features coming soon...</p></body></html>";
}

fn parseHtml(html: []const u8) void {
    link_count = 0;
    current_selection = 0;
    
    var i: usize = 0;
    while (i < html.len and link_count < MAX_LINKS) : (i += 1) {
        if (mem.startsWith(html[i..], "<a href=")) {
            var j: usize = i + 8;
            while (j < html.len and html[j] != '"') : (j += 1) {}
            const url_end = j;
            j += 1;
            
            var k: usize = j;
            while (k < html.len and html[k] != '>') : (k += 1) {}
            const text_start = k + 1;
            
            k = text_start;
            while (k < html.len and !mem.startsWith(html[k..], "</a>")) : (k += 1) {}
            const text_end = k;
            
            var url_buf: [128]u8 = undefined;
            var text_buf: [128]u8 = undefined;
            
            const url_len = @min(url_end - (i + 8), 127);
            const text_len = @min(text_end - text_start, 127);
            
            @memcpy(url_buf[0..url_len], html[i + 8 .. i + 8 + url_len]);
            @memcpy(text_buf[0..text_len], html[text_start .. text_start + text_len]);
            url_buf[url_len] = 0;
            text_buf[text_len] = 0;
            
            links[link_count] = Link{
                .url = url_buf,
                .text = text_buf,
                .selected = false,
            };
            link_count += 1;
        }
    }
}

fn renderPage(html: []const u8) void {
    clearScreen();
    printCentered("EnochBrowse v1.0", .white, .blue);
    screen_y += 1;
    
    var url_display: [80]u8 = undefined;
    const len = @min(current_url.len, 79);
    @memcpy(url_display[0..len], current_url[0..len]);
    url_display[len] = 0;
    
    printString("URL: ", .white, .blue);
    printString(&url_display, .light_cyan, .blue);
    screen_y += 1;
    printString("-" ** 80, .dark_grey, .blue);
    screen_y += 2;
    
    var y: usize = screen_y;
    var x: usize = 0;
    var i: usize = 0;
    while (i < html.len and y < 24) : (i += 1) {
        if (html[i] == '<') {
            while (i < html.len and html[i] != '>') : (i += 1) {}
            continue;
        }
        if (html[i] == '\n') {
            screen_x = 0;
            y += 1;
        } else if (y < 24) {
            writeVgaChar(html[i], setVgaColor(.light_grey, .black));
            if (screen_x >= 80) {
                screen_x = 0;
                y += 1;
            }
        }
    }
    
    screen_y = 24;
    screen_x = 0;
    printString("Links: ", .yellow, .black);
    if (link_count > 0) {
        for (links, 0..) |link, idx| {
            if (idx == current_selection) {
                printString("[*] ", .white, .green);
            } else {
                printString("[ ] ", .white, .black);
            }
            printString(&link.text, .light_blue, .black);
            if (idx < link_count - 1) {
                printString("  ", .black, .black);
            }
        }
    } else {
        printString("No links found", .dark_grey, .black);
    }
    
    screen_y += 1;
    printString("Navigate: Arrows/Enter  Reload: R  Quit: Q", .dark_grey, .black);
}

fn handleInput(scancode: u8) void {
    if (scancode & 0x80 != 0) return;
    
    switch (scancode) {
        0x48 => {
            if (current_selection > 0) {
                current_selection -= 1;
            }
        },
        0x50 => {
            if (current_selection < link_count - 1) {
                current_selection += 1;
            }
        },
        0x1C => {
            if (link_count > 0 and current_selection < link_count) {
                @memcpy(current_url[0..], links[current_selection].url[0..]);
                const html = fetchPage(&current_url);
                parseHtml(html);
                renderPage(html);
            }
        },
        0x13 => {
            const html = fetchPage(&current_url);
            parseHtml(html);
            renderPage(html);
        },
        0x10 => {
            clearScreen();
            printCentered("Goodbye!", .white, .blue);
            while (true) {
                const key = readKey();
                if (key == 0x01) break;
            }
            asm volatile ("jmp .");
        },
        else => {},
    }
}

pub fn main() void {
    const html = fetchPage(&current_url);
    parseHtml(html);
    renderPage(html);
    
    while (true) {
        if (readKey()) |scancode| {
            handleInput(scancode);
        }
        asm volatile ("hlt");
    }
}
