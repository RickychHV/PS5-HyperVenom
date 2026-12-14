/*
 * hvui: the graphical menu of PS5-HyperVenom.
 *
 * Draws on the Linux framebuffer and reads mice, keyboards and gamepads from
 * evdev, with no libraries besides libc, so that it fits in an initramfs.
 * It only shows things and writes down what the user chose: the manager script
 * does the work. If it fails, the manager falls back to the text menu.
 *
 * Everything is drawn on a 1920x1080 canvas and scaled to the real screen.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/input.h>
#include <linux/kd.h>
#include <linux/vt.h>
#include <poll.h>
#include <scsi/sg.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <sys/reboot.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/swap.h>
#include <sys/sysmacros.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define W 1920
#define H 1080
#define MAX_SYSTEMS 32
#define MAX_ROWS 96 /* with the systems inside every drive */
#define MAX_INPUTS 64
#define VISIBLE 4

struct glyph { uint16_t code; uint8_t w, h; int8_t x, y; uint8_t advance; uint32_t offset; };
struct font { const struct glyph *glyphs; int count, height; };
struct picture { int w, h; uint32_t offset; };
struct zone { const char *name, *rule; int x, y; };
#include "assets.h"

extern const uint8_t assets[];
__asm__(".section .rodata\n.global assets\nassets:\n.incbin \"assets.bin\"\n.previous\n");

typedef uint32_t color;
enum {
    WHITE = 0xf2f7fb, GREY = 0x93a9bd, DIM = 0x5d7389, CYAN = 0x35d0f0,
    CARD = 0x12253a, CARD_ON = 0x17405a, EDGE = 0x24405a, INK = 0x06121e,
    RED = 0xff7b72, GREEN = 0x4fe0a0,
    PURPLE = 0xa26bff, BLUE = 0x3f86ff, ORANGE = 0xff9a3c, PINK = 0xff6fb0
};

/* Spanish is the default. The same order is used by the scripts (lib/lang). */
enum { ENGLISH, SPANISH, FRENCH, GERMAN, LANGUAGES };
static const char *const codes[] = { "en", "es", "fr", "de" };
static int language = SPANISH;
static const char *tr(const char *en, const char *es, const char *fr, const char *de) {
    return (const char *[]){ en, es, fr, de }[language];
}

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

/* ---------- painting ---------- */

static color back[W * H], scene[W * H], front[W * H];

static color mix(color a, color b, int t) { /* t: 0 = a, 255 = b */
    unsigned rb = ((a & 0xff00ff) * (255 - t) + (b & 0xff00ff) * t + 0x800080) >> 8;
    unsigned g = ((a & 0x00ff00) * (255 - t) + (b & 0x00ff00) * t + 0x008000) >> 8;
    return (rb & 0xff00ff) | (g & 0x00ff00);
}

static void dot(color *to, int x, int y, color c, int alpha) {
    if (x >= 0 && y >= 0 && x < W && y < H && alpha > 0)
        to[y * W + x] = mix(to[y * W + x], c, alpha > 255 ? 255 : alpha);
}

static float root(float v) { /* Newton, to avoid needing libm */
    if (v <= 0) return 0;
    float r = v > 1 ? v / 2 : 1;
    for (int i = 0; i < 12; i++) r = (r + v / r) / 2;
    return r;
}

/* Rounded box. With line > 0 only its edge is painted. */
static void box(int x, int y, int w, int h, int r, color c, int alpha, int line) {
    for (int j = 0; j < h; j++)
        for (int i = 0; i < w; i++) {
            int near_side = i < r || i >= w - r, near_top = j < r || j >= h - r;
            float inside; /* distance to the edge, in pixels */
            if (near_side && near_top) {
                float dx = i < r ? r - i - .5f : i - (w - r) + .5f;
                float dy = j < r ? r - j - .5f : j - (h - r) + .5f;
                inside = r - root(dx * dx + dy * dy) + .5f;
            } else {
                int dx = i < w - 1 - i ? i : w - 1 - i, dy = j < h - 1 - j ? j : h - 1 - j;
                inside = (dx < dy ? dx : dy) + 1;
                if (line && inside > line) { if (!near_top) i = w - 1 - i > i ? w - line - 1 : i; continue; }
            }
            float a = inside > 1 ? 1 : inside;
            if (line && inside > line) a = 1 - (inside - line);
            if (a > 0) dot(scene, x + i, y + j, c, (int)(a * alpha));
        }
}

static void image(const struct picture *p, int x, int y) {
    const uint8_t *s = assets + p->offset;
    for (int j = 0; j < p->h; j++)
        for (int i = 0; i < p->w; i++, s += 4)
            dot(scene, x + i, y + j, s[0] << 16 | s[1] << 8 | s[2], s[3]);
}

static void icon(const struct picture *p, int x, int y, color c) {
    const uint8_t *s = assets + p->offset;
    for (int j = 0; j < p->h; j++)
        for (int i = 0; i < p->w; i++) dot(scene, x + i, y + j, c, *s++);
}

static int next_char(const char **s) { /* UTF-8; anything broken becomes '?' */
    const unsigned char *p = (const unsigned char *)*s;
    int c = *p++, more = c < 0x80 ? 0 : c >= 0xf0 ? 3 : c >= 0xe0 ? 2 : c >= 0xc0 ? 1 : -1;
    if (more < 0) c = '?';
    else if (more) {
        c &= 0x3f >> more;
        while (more--) {
            if ((*p & 0xc0) != 0x80) { c = '?'; break; }
            c = c << 6 | (*p++ & 0x3f);
        }
    }
    *s = (const char *)p;
    return c;
}

static const struct glyph *find_glyph(const struct font *f, int code) {
    for (int i = 0; i < f->count; i++) if (f->glyphs[i].code == code) return &f->glyphs[i];
    return find_glyph(f, '?');
}

static int text_width(const struct font *f, const char *s) {
    int w = 0;
    while (*s) w += find_glyph(f, next_char(&s))->advance;
    return w;
}

/* Writes one line. With max > 0, text that does not fit ends in an ellipsis. */
static int text(const struct font *f, int x, int y, color c, const char *s, int max) {
    int cut = max > 0 && text_width(f, s) > max;
    int end = x + max - (cut ? find_glyph(f, 0x2026)->advance : 0);
    while (*s || cut) {
        const struct glyph *g = *s ? find_glyph(f, next_char(&s)) : find_glyph(f, 0x2026);
        if (cut && x + g->advance > end) { g = find_glyph(f, 0x2026); cut = 0; s = ""; }
        const uint8_t *m = assets + g->offset;
        for (int j = 0; j < g->h; j++)
            for (int i = 0; i < g->w; i++) dot(scene, x + g->x + i, y + g->y + j, c, *m++);
        x += g->advance;
    }
    return x;
}

static void centered(const struct font *f, int x, int w, int y, color c, const char *s) {
    int size = text_width(f, s);
    text(f, size > w ? x : x + (w - size) / 2, y, c, s, w);
}

/* Breaks text in lines at spaces and newlines. Returns the height used. */
static int paragraph(const struct font *f, int x, int y, int w, color c, const char *s, int paint) {
    int top = y;
    char line[512];
    while (*s) {
        int used = 0, fits = 0;
        while (s[used] && s[used] != '\n' && used < (int)sizeof line - 1) {
            int word = used;
            while (s[word] == ' ') word++;
            while (s[word] && s[word] != ' ' && s[word] != '\n' && word < (int)sizeof line - 1) word++;
            memcpy(line, s, word); line[word] = 0;
            if (fits && text_width(f, line) > w) break;
            fits = used = word;
        }
        memcpy(line, s, fits); line[fits] = 0;
        if (paint) text(f, x, y, c, line, w);
        y += f->height + 8;
        s += fits;
        while (*s == ' ') s++;
        if (*s == '\n') s++;
    }
    return y - top;
}

/* ---------- screen ---------- */

static int fb = -1, tty = -1, fb_w, fb_h, fb_line, view_w, view_h, view_x, view_y;
static int red_at = 16, green_at = 8, blue_at = 0;
static color *row;
static int small_screen; /* the screen shows 1920x1080, whatever the size of the buffer */
static int mouse_x = W / 2, mouse_y = H / 2, mouse_seen, drawn_x, drawn_y, drawn;

static int open_screen(const char *file, const char *size) {
    fb = open(file, O_RDWR | O_CLOEXEC | (size ? O_CREAT : 0), 0600);
    if (fb < 0) return -1;
    if (size) { /* a plain file, for tests */
        if (sscanf(size, "%dx%d", &fb_w, &fb_h) != 2) return -1;
        fb_line = fb_w * 4;
    } else {
        struct fb_var_screeninfo v;
        struct fb_fix_screeninfo f;
        if (ioctl(fb, FBIOGET_VSCREENINFO, &v) || ioctl(fb, FBIOGET_FSCREENINFO, &f)) return -1;
        if (v.bits_per_pixel != 32 || v.red.length != 8) return -1;
        fb_w = v.xres; fb_h = v.yres; fb_line = f.line_length;
        red_at = v.red.offset; green_at = v.green.offset; blue_at = v.blue.offset;
    }
    if (small_screen && fb_w > 1920) fb_w = 1920; /* only its top left part is seen */
    if (small_screen && fb_h > 1080) fb_h = 1080;
    if (fb_w < 320 || fb_h < 200) return -1;
    view_w = fb_w; view_h = fb_w * H / W;
    if (view_h > fb_h) { view_h = fb_h; view_w = fb_h * W / H; }
    view_x = (fb_w - view_w) / 2; view_y = (fb_h - view_h) / 2;
    row = calloc(fb_w, sizeof *row);
    for (int y = 0; row && y < fb_h; y++)
        if (pwrite(fb, row, fb_w * 4, (off_t)y * fb_line) < 0) return -1;
    memset(front, 0xff, sizeof front);
    return row ? 0 : -1;
}

/* Sends the part of the canvas rows y0..y1 that changed between x0 and x1. */
static void send_rows(int y0, int y1, int x0, int x1) {
    int fy0 = (long)y0 * view_h / H, fy1 = ((long)(y1 + 1) * view_h + H - 1) / H;
    int fx0 = (long)x0 * view_w / W, fx1 = ((long)(x1 + 1) * view_w + W - 1) / W;
    if (view_w != W) { fy0 -= 2; fx0 -= 2; fy1 += 2; fx1 += 2; }
    if (fy0 < 0) fy0 = 0;
    if (fx0 < 0) fx0 = 0;
    if (fy1 > view_h) fy1 = view_h;
    if (fx1 > view_w) fx1 = view_w;
    for (int fy = fy0; fy < fy1; fy++) {
        int sy = view_h == H ? fy << 8 : (int)(((long)fy * 2 + 1) * H * 128 / view_h) - 128;
        if (sy < 0) sy = 0;
        const color *a = front + (sy >> 8) * W, *b = (sy >> 8) + 1 < H ? a + W : a;
        for (int fx = fx0; fx < fx1; fx++) {
            color c;
            if (view_w == W) c = a[fx];
            else {
                int sx = (int)(((long)fx * 2 + 1) * W * 128 / view_w) - 128;
                if (sx < 0) sx = 0;
                int i = sx >> 8, k = i + 1 < W ? i + 1 : i;
                c = mix(mix(a[i], a[k], sx & 255), mix(b[i], b[k], sx & 255), sy & 255);
            }
            row[fx] = (c >> 16 & 255) << red_at | (c >> 8 & 255) << green_at | (c & 255) << blue_at;
        }
        if (pwrite(fb, row + fx0, (fx1 - fx0) * 4,
                   (off_t)(fy + view_y) * fb_line + (fx0 + view_x) * 4) < 0) return;
    }
}

/* Shows the scene with the pointer on top. Only what changed is sent. */
static void present(int everything) {
    static color line[W];
    int ph = P_POINTER.h, pw = P_POINTER.w;
    int first = H, last = -1, left = W, right = -1;
    for (int y = 0; y < H; y++) {
        int on_new = mouse_seen && y >= mouse_y && y < mouse_y + ph;
        int on_old = drawn && y >= drawn_y && y < drawn_y + ph;
        if (!everything && !on_new && !on_old) continue;
        memcpy(line, scene + y * W, sizeof line);
        if (on_new) {
            const uint8_t *s = assets + P_POINTER.offset + (y - mouse_y) * pw * 4;
            for (int i = 0; i < pw && mouse_x + i < W; i++, s += 4)
                line[mouse_x + i] = mix(line[mouse_x + i], s[0] << 16 | s[1] << 8 | s[2], s[3]);
        }
        color *was = front + y * W;
        if (!memcmp(line, was, sizeof line)) continue;
        int x0 = 0, x1 = W - 1;
        while (line[x0] == was[x0]) x0++;
        while (line[x1] == was[x1]) x1--;
        memcpy(was, line, sizeof line);
        if (y < first) first = y;
        if (y > last) last = y;
        if (x0 < left) left = x0;
        if (x1 > right) right = x1;
    }
    if (last >= 0) send_rows(first, last, left, right);
    drawn = mouse_seen; drawn_x = mouse_x; drawn_y = mouse_y;
}

static void make_back(void) {
    for (int y = 0; y < H; y++)
        for (int x = 0; x < W; x++) {
            color c = mix(0x0d1b2c, 0x050b14, y * 255 / H);
            float dx = (x - 310) / 420.f, dy = (y - 282) / 420.f, d = dx * dx + dy * dy;
            if (d < 1) c = mix(c, 0x1c6f93, (int)((1 - d) * (1 - d) * 130));
            back[y * W + x] = c;
        }
}

/* ---------- state ---------- */

struct system { char dev[64], name[96], detail[160], key[96], disk[32], own[32]; int ok, plain, windows, twin;
    int sub, box, subs; }; /* sub: a file inside a drive (lib/subcart); box: a drive that only has those; subs: how many */
static struct system systems[MAX_SYSTEMS], found[MAX_SYSTEMS];
static struct system rows[MAX_ROWS]; /* all that the last scan said */
static int row_count;
static char opened[32]; /* the drive whose systems are on the screen, or empty for the list of drives */
static int count, scanned, scroll;

struct button { const char *action; const struct picture *icon; const char *name[LANGUAGES], *help[LANGUAGES]; };
static struct button buttons[7], main_buttons[7];
static int button_count, main_count;

static int focus;       /* 0..count-1: systems; from count on: buttons */
static int last_button;
static int on_eject;    /* the button of the card with the focus: 0 start, 1 eject, 2 its systems */

static struct {
    int open, choice, choices;
    char title[160], body[700], action[128], other[128]; /* what the first and the second of three do */
    const char *labels[3];
    char key[96];
    const struct picture *icon;
} ask;

static int dirty = 1, finished, scan_again = 1;
static char message[400], machine[64] = "?", kernel[64] = "?";
static const char *state_dir = "/run/hypervenom", *scan_command = "/hypervenom/scan";
static const char *partitions_file = "/proc/partitions";

static void read_line(const char *file, char *to, size_t size) {
    FILE *f = fopen(file, "re");
    if (!f) return;
    if (fgets(to, size, f)) to[strcspn(to, "\n")] = 0;
    fclose(f);
}

/* From the guard (lib/thermal): asking the sensors here as well would be too much,
 * some of them belong to the power controller of the console. */
static int temperature(void) {
    char path[300], value[64] = "";
    snprintf(path, sizeof path, "%s/temperature", state_dir);
    read_line(path, value, sizeof value);
    return atoi(value);
}

/* What is left in the PlayStation gamepads, on a cable or not: "95 %" or "95 · 40 %".
 * Returns the lowest, or -1 without any. The driver only tells steps of 10. */
static const char *power_dir = "/sys/class/power_supply";
static int pad_battery(char *out, size_t size, int *charging) {
    DIR *d = opendir(power_dir);
    struct dirent *e;
    int lowest = -1;
    size_t n = 0;
    *out = 0; *charging = 0;
    while (d && (e = readdir(d))) {
        char path[512], value[32] = "";
        if (strncmp(e->d_name, "ps-controller-battery-", 22)) continue;
        snprintf(path, sizeof path, "%s/%s/capacity", power_dir, e->d_name);
        read_line(path, value, sizeof value);
        if (!*value) continue;
        int left = atoi(value);
        if (lowest < 0 || left < lowest) lowest = left;
        if (n + 12 < size) n += snprintf(out + n, size - n, "%s%d", n ? " · " : "", left);
        snprintf(path, sizeof path, "%s/%s/status", power_dir, e->d_name);
        read_line(path, value, sizeof value);
        if (!strcmp(value, "Charging") || !strcmp(value, "Full")) *charging = 1;
    }
    if (d) closedir(d);
    if (n) snprintf(out + n, size - n, " %%");
    return lowest;
}

/* The "1080p" button: the kernel believes that the screen only knows 1920x1080. */
static int safe_screen(void) {
    char path[300];
    snprintf(path, sizeof path, "%s/safe-screen", state_dir);
    return !access(path, F_OK);
}

static void open_question(const char *title, const char *body, const char *action,
                          const char *yes, const char *no, int choice) {
    memset(&ask, 0, sizeof ask);
    ask.open = 1;
    snprintf(ask.title, sizeof ask.title, "%s", title);
    snprintf(ask.body, sizeof ask.body, "%s", body);
    snprintf(ask.action, sizeof ask.action, "%s", action);
    ask.labels[0] = yes; ask.labels[1] = no;
    ask.choices = no ? 2 : 1;
    ask.choice = choice;
}

/* Names a drive: its disk, or its partition if it is not a USB one. */
static const char *drive_of(const struct system *s) {
    static char part[64];
    if (*s->disk) return s->disk;
    snprintf(part, sizeof part, "%.60s", s->dev);
    part[strcspn(part, "#")] = 0;
    return part;
}

/* Which buttons a card has. */
static int has_part(const struct system *s, int part) {
    return part == 0 ? !s->box : part == 1 ? *s->disk && !s->sub : s->subs > 0;
}

static const struct picture *icon_of(const struct system *s) {
    return s->windows ? &I_WINDOWS : s->plain || s->twin ? &I_NO_BOOT : &I_DISK;
}

/* Why a drive cannot be started. */
static void explain(const struct system *s) {
    char body[400];
    if (s->plain) {
        snprintf(body, sizeof body, "%s\n \n%s", s->detail,
                 tr("Nothing to start was found on this drive. Its files were not touched. You can leave it plugged in or eject it from the list.",
                    "No encontré nada para arrancar en este disco. No se tocaron sus archivos. Puedes dejarlo conectado o expulsarlo desde la lista.",
                    "Rien à démarrer sur ce disque. Ses fichiers n'ont pas été touchés. Tu peux le laisser branché ou l'éjecter depuis la liste.",
                    "Auf diesem Laufwerk gibt es nichts zu starten. Die Dateien blieben unberührt. Du kannst es angeschlossen lassen oder in der Liste auswerfen."));
        open_question(tr("This drive is not bootable", "Este disco no es booteable", "Ce disque n'est pas amorçable", "Laufwerk nicht startfähig"),
                      body, "", tr("Got it", "Entendido", "Compris", "Verstanden"), NULL, 0);
        ask.icon = icon_of(s);
        return;
    }
    if (s->box) {
        snprintf(body, sizeof body, "%s\n \n%s", s->detail,
                 tr("This drive holds several systems. Open the list to pick one?",
                    "Este disco lleva varios sistemas. ¿Abrir la lista para elegir uno?",
                    "Ce disque contient plusieurs systèmes. Ouvrir la liste pour en choisir un ?",
                    "Dieses Laufwerk enthält mehrere Systeme. Liste öffnen und eines wählen?"));
        open_question(s->name, body, "", tr("See systems", "Ver sistemas", "Voir les systèmes", "Systeme zeigen"), tr("No", "No", "Non", "Nein"), 0);
        snprintf(ask.action, sizeof ask.action, "systems %s", drive_of(s));
        ask.icon = icon_of(s);
        return;
    }
    if (s->twin) {
        snprintf(body, sizeof body, "%s\n \n%s", s->detail,
                 tr("Two connected drives have the same names, like a clone and its original. If you started one, it could change files on the other.\n \nEject one of the two from the list and you can start the other.",
                    "Dos discos conectados tienen los mismos nombres, como un clon y su original. Si iniciaras uno, podría cambiar archivos del otro.\n \nExpulsa uno de los dos desde la lista y podrás iniciar el otro.",
                    "Deux disques branchés ont les mêmes noms, comme un clone et son original. Si tu en démarrais un, il pourrait modifier les fichiers de l'autre.\n \nÉjecte l'un des deux depuis la liste et tu pourras démarrer l'autre.",
                    "Zwei angeschlossene Laufwerke haben dieselben Namen, wie ein Klon und sein Original. Beim Start könnte eines die Dateien des anderen ändern.\n \nWirf eines der beiden in der Liste aus, dann kannst du das andere starten."));
        open_question(tr("Twin drives", "Discos gemelos", "Disques jumeaux", "Zwillings-Laufwerke"),
                      body, "", tr("Got it", "Entendido", "Compris", "Verstanden"), NULL, 0);
        ask.icon = icon_of(s);
        return;
    }
    open_question(s->name, !s->windows ? s->detail :
                  tr("HyperVenom only runs Linux systems. To use this Windows:\n \n1. Choose Restart in this menu.\n2. In the PS5 system, load PSWloader.",
                     "HyperVenom solo corre sistemas Linux. Para usar este Windows:\n \n1. Elige Reiniciar en este menú.\n2. En el sistema de la PS5 (GameOS), carga PSWloader.",
                     "HyperVenom ne lance que des systèmes Linux. Pour utiliser ce Windows :\n \n1. Choisis Redémarrer dans ce menu.\n2. Dans le système de la PS5 (GameOS), charge PSWloader.",
                     "HyperVenom startet nur Linux-Systeme. So nutzt du dieses Windows:\n \n1. Wähle Neu starten in diesem Menü.\n2. Lade im PS5-System (GameOS) PSWloader."),
                  "", s->windows ? tr("Got it", "Entendido", "Compris", "Verstanden") : tr("Close", "Cerrar", "Fermer", "Schließen"), NULL, 0);
    ask.icon = icon_of(s);
}

/* Starting a system. One that brings its own PS5 kernel can also run without
 * HyperVenom, so the user chooses. found: it was just plugged in. */
static void ask_start(const struct system *s, int found) {
    char body[700], action[128], detail[300];
    snprintf(detail, sizeof detail, "%s%s%s", found ? tr("Detected:", "Detectado:", "Détecté :", "Erkannt:") : "", found ? "  " : "", s->detail);
    snprintf(action, sizeof action, "cartridge %s", s->dev);
    if (!*s->own) {
        snprintf(body, sizeof body, "%s\n \n%s", detail,
                 tr("Run it with the PS5 kernel that is in RAM?\nOnly run drives you trust.",
                    "¿Quieres correrlo con el kernel de PS5 que está en la RAM?\nUsa solo discos de confianza.",
                    "Le lancer avec le noyau PS5 qui est en RAM ?\nN'utilise que des disques de confiance.",
                    "Mit dem PS5-Kernel aus dem RAM starten?\nNutze nur Laufwerke, denen du vertraust."));
        open_question(s->name, body, action, tr("Yes, start", "Sí, iniciar", "Oui, démarrer", "Ja, starten"), tr("No", "No", "Non", "Nein"), 0);
    } else {
        snprintf(body, sizeof body, tr(
                 "%s\n \nThis system brings its own PS5 kernel (%s). Which one do you want to use?\n \n"
                 "HyperVenom: it stays in RAM. You can come back to this menu and swap drives.\n"
                 "Its kernel: starts as always, without HyperVenom. To come back you will need to load it again from the PS5.",
                 "%s\n \nEste sistema trae su propio kernel de PS5 (%s). ¿Cuál quieres usar?\n \n"
                 "HyperVenom: sigue en la RAM. Puedes volver a este menú y cambiar de disco.\n"
                 "Su kernel: arranca como siempre, sin HyperVenom. Para volver tendrás que cargarlo otra vez desde la PS5.",
                 "%s\n \nCe système a son propre noyau PS5 (%s). Lequel veux-tu utiliser ?\n \n"
                 "HyperVenom : il reste en RAM. Tu peux revenir à ce menu et changer de disque.\n"
                 "Son noyau : démarre comme d'habitude, sans HyperVenom. Pour revenir, il faudra le relancer depuis la PS5.",
                 "%s\n \nDieses System hat einen eigenen PS5-Kernel (%s). Welchen möchtest du nutzen?\n \n"
                 "HyperVenom: bleibt im RAM. Du kannst zu diesem Menü zurück und Laufwerke wechseln.\n"
                 "Sein Kernel: startet wie immer, ohne HyperVenom. Danach musst du es erneut über die PS5 laden."), detail, s->own);
        open_question(s->name, body, action, "HyperVenom", tr("Its kernel", "Su kernel", "Son noyau", "Sein Kernel"), 0);
        ask.labels[2] = tr("Cancel", "Cancelar", "Annuler", "Abbrechen");
        ask.choices = 3;
        snprintf(ask.other, sizeof ask.other, "ownkernel %s", s->dev);
    }
    snprintf(ask.key, sizeof ask.key, "%s", s->key);
}

/* ---------- layout ---------- */

#define PANEL_X 660
#define PANEL_W 1180
#define CARD_Y 218
#define CARD_H 128
#define CARD_STEP 146
#define BAR_Y 868
#define BAR_H 124

static void card_at(int i, int *x, int *y, int *w, int *h) {
    *x = PANEL_X; *y = CARD_Y + (i - scroll) * CARD_STEP; *w = PANEL_W; *h = CARD_H;
}

static void start_at(int i, int *x, int *y, int *w, int *h) {
    card_at(i, x, y, w, h);
    *x += *w - (systems[i].sub ? 212 : systems[i].subs ? 496 : 300); *y += 34; *w = 178; *h = 60;
}

static void eject_at(int i, int *x, int *y, int *w, int *h) {
    card_at(i, x, y, w, h);
    *x += *w - (systems[i].subs ? 300 : 104); *y += 34; *w = 70; *h = 60;
}

/* Right after eject: opens the list of the systems inside the drive. */
static void systems_at(int i, int *x, int *y, int *w, int *h) {
    card_at(i, x, y, w, h);
    *x += *w - 212; *y += 34; *w = 178; *h = 60;
}

static void button_at(int i, int *x, int *y, int *w, int *h) {
    int gap = 10;
    *w = (PANEL_W - gap * (button_count - 1)) / button_count;
    *x = PANEL_X + i * (*w + gap); *y = BAR_Y; *h = BAR_H;
}

/* Spanish goes first on the screen, as the default. */
static const struct { int language; const char *name; } shown[LANGUAGES] = {
    { SPANISH, "Español" }, { ENGLISH, "English" }, { FRENCH, "Français" }, { GERMAN, "Deutsch" }
};
static void clock_at(int i, int *x, int *y, int *w, int *h) {
    (void)i; *x = 1090; *y = 54; *w = 286; *h = 80;
}
static void language_at(int i, int *x, int *y, int *w, int *h) {
    *w = 112; *h = 54; *x = PANEL_X + PANEL_W - (LANGUAGES - i) * *w; *y = 67;
}
static int shown_now(void) {
    int i = 0;
    while (shown[i].language != language) i++;
    return i;
}

static int pads; /* any gamepad */
static int keyboards; /* without one, the terminal would be a dead end */
static int test_touchpad;
static int wireless; /* lib/bluetooth waits for the gamepads of this console */
static int ps5_pads; /* DualSense gamepads, on a cable or over Bluetooth */
#define VERSION "3.9.2" /* shown under the logo, so that an update can be told apart */

/* ---------- clock and map ---------- */

#define ZONES (int)(sizeof zones / sizeof *zones)
#define MAP_X ((W - P_MAP.w) / 2)
#define MAP_Y 178
static int map_open, picked, place = -1; /* positions in zones[]; -1: not known, use UTC */
static long offsets[sizeof zones / sizeof *zones];

static int find_zone(const char *name) {
    for (int i = 0; i < ZONES; i++) if (!strcmp(zones[i].name, name)) return i;
    return -1;
}
static struct tm time_in(int zone) {
    struct tm t = {0};
    time_t seconds = time(NULL);
    setenv("TZ", zone < 0 ? "UTC0" : zones[zone].rule, 1);
    tzset();
    localtime_r(&seconds, &t);
    return t;
}
/* The PS5 gives no clock: without help from the loader or a guest, it is 1970. */
static const char *clock_text(int zone) {
    static char s[16];
    struct tm t = time_in(zone);
    if (time(NULL) < 1700000000) return "--:--";
    strftime(s, sizeof s, "%H:%M", &t);
    return s;
}
static const char *city(int zone) { /* America/Mexico_City -> Mexico City */
    static char s[64];
    const char *last = strrchr(zones[zone].name, '/');
    snprintf(s, sizeof s, "%s", last ? last + 1 : zones[zone].name);
    for (char *c = s; *c; c++) if (*c == '_') *c = ' ';
    return s;
}
static void open_map(void) {
    for (int i = 0; i < ZONES; i++) offsets[i] = time_in(i).tm_gmtoff;
    picked = place >= 0 ? place : find_zone("America/Mexico_City");
    if (picked < 0) picked = 0;
    map_open = 1;
}
static void use_place(void) {
    /* "timezone" is for this menu; "timezone-chosen", for the systems it starts. */
    static const char *const files[] = { "timezone", "timezone-chosen" };
    place = picked; map_open = 0;
    for (int i = 0; i < 2; i++) {
        char path[300];
        snprintf(path, sizeof path, "%s/%s", state_dir, files[i]);
        FILE *f = fopen(path, "we");
        if (f) { fprintf(f, "%s\n", zones[place].name); fclose(f); }
    }
}
static void pick_near(int x, int y) {
    long best = -1;
    for (int i = 0; i < ZONES; i++) {
        long dx = zones[i].x - x, dy = zones[i].y - y, d = dx * dx + dy * dy;
        if (best < 0 || d < best) { best = d; picked = i; }
    }
}
/* The closest city that way; being off to a side counts as being farther. */
static void pick_towards(int dx, int dy) {
    long best = -1;
    int from = picked;
    for (int i = 0; i < ZONES; i++) {
        long x = zones[i].x - zones[from].x, y = zones[i].y - zones[from].y;
        long ahead = x * dx + y * dy, aside = x * dy + y * dx, d = ahead * ahead + 4 * aside * aside;
        if (ahead > 0 && (best < 0 || d < best)) { best = d; picked = i; }
    }
}
enum { MAP_USE, MAP_CANCEL, MAP_LAND };
static void map_at(int i, int *x, int *y, int *w, int *h) {
    if (i == MAP_LAND) { *x = MAP_X; *y = MAP_Y; *w = P_MAP.w; *h = P_MAP.h; }
    else { *w = 360; *h = 72; *x = W / 2 + (i == MAP_USE ? -372 : 12); *y = 922; }
}
static void map_click(int at) {
    if (at == MAP_LAND) pick_near(mouse_x - MAP_X, mouse_y - MAP_Y);
    else if (at == MAP_USE) use_place();
    else map_open = 0;
}
static void render_map(void) {
    char s[200];
    int x, y, w, h;
    long offset = offsets[picked], minutes = labs(offset) / 60;
    centered(&F_TITLE, 0, W, 44, WHITE, tr("Where are you?", "¿Dónde estás?", "Où es-tu ?", "Wo bist du?"));
    centered(&F_SMALL, 0, W, 116, GREY,
             tr("Click near your city or use the arrows. The systems you start will use this time zone too.",
                "Haz clic cerca de tu ciudad o usa las flechas. Los sistemas que inicies también usarán esta zona horaria.",
                "Clique près de ta ville ou utilise les flèches. Les systèmes démarrés utiliseront aussi ce fuseau horaire.",
                "Klicke nahe deiner Stadt oder nutze die Pfeile. Gestartete Systeme nutzen diese Zeitzone ebenfalls."));
    icon(&P_MAP, MAP_X, MAP_Y, EDGE);
    for (int i = 0; i < ZONES; i++) /* the places that share the hour are lit */
        box(MAP_X + zones[i].x - 3, MAP_Y + zones[i].y - 3, 6, 6, 3, offsets[i] == offset ? CYAN : DIM, 255, 0);
    box(MAP_X + zones[picked].x - 13, MAP_Y + zones[picked].y - 13, 26, 26, 13, WHITE, 255, 3);
    box(MAP_X + zones[picked].x - 5, MAP_Y + zones[picked].y - 5, 10, 10, 5, WHITE, 255, 0);
    centered(&F_TITLE, 0, W, 786, WHITE, city(picked));
    snprintf(s, sizeof s, minutes % 60 ? "%s  ·  %s  ·  UTC%c%ld:%02ld" : "%s  ·  %s  ·  UTC%c%ld", zones[picked].name,
             clock_text(picked), offset < 0 ? '-' : '+', minutes / 60, minutes % 60);
    centered(&F_TEXT, 0, W, 850, GREY, s);
    map_at(MAP_USE, &x, &y, &w, &h);
    box(x, y, w, h, 16, CYAN, 255, 0);
    centered(&F_BOLD, x, w, y + 17, INK, tr("Use this time", "Usar esta hora", "Utiliser cette heure", "Diese Zeit nutzen"));
    map_at(MAP_CANCEL, &x, &y, &w, &h);
    box(x, y, w, h, 16, CARD, 255, 0); box(x, y, w, h, 16, EDGE, 255, 2);
    centered(&F_BOLD, x, w, y + 17, WHITE, tr("Cancel", "Cancelar", "Annuler", "Abbrechen"));
    centered(&F_SMALL, 0, W, 1018, DIM, tr("Arrows: move  ·  Enter: use  ·  Esc: cancel", "Flechas: mover  ·  Enter: usar  ·  Esc: cancelar",
             "Flèches : déplacer  ·  Entrée : utiliser  ·  Échap : annuler", "Pfeile: bewegen  ·  Enter: nutzen  ·  Esc: abbrechen"));
}

#define ASK_W 980
static int ask_h(void) { return 284 + paragraph(&F_TEXT, 0, 0, ASK_W - 120, 0, ask.body, 0); }
static void choice_at(int i, int *x, int *y, int *w, int *h) {
    int height = ask_h(), gap = 24;
    *w = (ASK_W - 120 - gap * (ask.choices - 1)) / ask.choices; *h = 78;
    *x = (W - ASK_W) / 2 + 60 + i * (*w + gap);
    *y = (H - height) / 2 + height - 60 - *h;
}

/* ---------- help ---------- */

/* Looks like a web page: the topics on the left, the chosen one on the right. The
 * text is lib/help/LANGUAGE.txt: a line with "# " starts a topic. */
#define MAX_TOPICS 10
static const char *help_dir = "/hypervenom/help";
static char help_text[16384];
static struct { const char *title, *body; } topics[MAX_TOPICS];
static int help_open, topic, topic_count; /* topic == topic_count: the button to close */
static int page;                          /* the topic on the right */

static void load_help(void) {
    char path[300];
    topic_count = 0;
    snprintf(path, sizeof path, "%s/%s.txt", help_dir, codes[language]);
    FILE *f = fopen(path, "re");
    if (!f) return;
    help_text[fread(help_text, 1, sizeof help_text - 1, f)] = 0;
    fclose(f);
    char *s = help_text;
    while (s && *s && topic_count < MAX_TOPICS) {
        if (strncmp(s, "# ", 2)) break;
        char *end = strchr(s, '\n');
        if (!end) break;
        *end = 0;
        topics[topic_count].title = s + 2; topics[topic_count++].body = end + 1;
        s = strstr(end + 1, "\n# ");
        if (s) { *s = 0; s++; }
    }
}
static void open_help(void) {
    load_help();
    if (topic_count) { help_open = 1; topic = page = 0; }
}

#define PAGE_X 620
#define PAGE_Y 176
#define PAGE_W 1230
#define PAGE_H 812
static void help_at(int i, int *x, int *y, int *w, int *h) {
    *x = 70; *w = 500; *h = 62;
    *y = i < topic_count ? PAGE_Y + i * 76 : PAGE_Y + PAGE_H - *h;
}
static void choose_topic(int i) {
    if (i < 0 || i > topic_count) return;
    topic = i;
    if (i < topic_count) page = i;
}
static void render_help(void) {
    int x, y, w, h;
    box(0, 0, W, 128, 0, 0x0f2033, 255, 0);
    box(0, 126, W, 2, 0, CYAN, 160, 0);
    text(&F_TITLE, 70, 36, WHITE, tr("HyperVenom help", "Ayuda de HyperVenom", "Aide de HyperVenom", "HyperVenom-Hilfe"), 1100);
    text(&F_SMALL, 1500, 52, GREY, "by Riky.ch  ·  v" VERSION, 350);
    for (int i = 0; i <= topic_count; i++) {
        int on = topic == i && !ask.open, open = page == i, close = i == topic_count;
        help_at(i, &x, &y, &w, &h);
        if (close) box(x, y, w, h, 16, on ? CYAN : CARD, 255, 0);
        else if (open) box(x, y, w, h, 14, CARD_ON, 255, 0);
        if (close || on) box(x, y, w, h, 14, on ? CYAN : EDGE, 255, 2);
        if (close) centered(&F_BOLD, x, w, y + 12, on ? INK : WHITE, tr("Back", "Volver", "Retour", "Zurück"));
        else text(&F_SMALL, x + 24, y + 17, open ? WHITE : GREY, topics[i].title, w - 40);
    }
    box(PAGE_X, PAGE_Y, PAGE_W, PAGE_H, 20, CARD, 235, 0);
    box(PAGE_X, PAGE_Y, PAGE_W, PAGE_H, 20, EDGE, 255, 2);
    text(&F_TITLE, PAGE_X + 44, PAGE_Y + 30, WHITE, topics[page].title, PAGE_W - 88);
    int used = paragraph(&F_SMALL, PAGE_X + 44, PAGE_Y + 112, PAGE_W - 88, 0xc6d6e4, topics[page].body, 1);
    if (used > PAGE_H - 112 - 16) fprintf(stderr, "hvui: help: \"%s\" does not fit\n", topics[page].title);
    centered(&F_SMALL, 0, W, 1018, DIM, tr("Arrows: change topic  ·  Esc or O: back", "Flechas: cambiar de tema  ·  Esc u O: volver",
             "Flèches : changer de sujet  ·  Échap ou O : retour", "Pfeile: Thema wechseln  ·  Esc oder O: zurück"));
}

static int inside(void (*at)(int, int *, int *, int *, int *), int i) {
    int x, y, w, h;
    at(i, &x, &y, &w, &h);
    return mouse_x >= x && mouse_x < x + w && mouse_y >= y && mouse_y < y + h;
}

/* What the pointer is over: an index as in focus, or -1. */
static int under_mouse(void) {
    if (ask.open) {
        for (int i = 0; i < ask.choices; i++) if (inside(choice_at, i)) return i;
        return -1;
    }
    if (help_open) {
        for (int i = 0; i <= topic_count; i++) if (inside(help_at, i)) return i;
        return -1;
    }
    if (map_open) {
        for (int i = 0; i <= MAP_LAND; i++) if (inside(map_at, i)) return i;
        return -1;
    }
    if (inside(clock_at, 0)) return count + button_count + 1;
    for (int i = scroll; i < count && i < scroll + VISIBLE; i++) if (inside(card_at, i)) return i;
    for (int i = 0; i < button_count; i++) if (inside(button_at, i)) return count + i;
    for (int i = 0; i < LANGUAGES; i++) if (inside(language_at, i)) return count + button_count;
    return -1;
}

/* What the light of the PS5 means. The script lib/light leaves the state in a
 * file, and only on a console that has the light. */
static void legend(void) {
    static const struct { const char *state; color c; const char *name[LANGUAGES]; } lights[] = {
        { "menu", PURPLE, { "Menu", "Menú", "Menu", "Menü" } },
        { "busy", BLUE, { "Breathing: wait, do not unplug", "Respira: espera, no desconectes",
                          "Respire : attends, reste branché", "Atmet: warten, nicht abziehen" } },
        { "running", WHITE, { "A system is running", "Sistema en marcha", "Système en marche", "Ein System läuft" } },
        { "unplug", ORANGE, { "You can unplug the drive", "Ya puedes quitar el disco",
                              "Tu peux débrancher le disque", "Du kannst es abziehen" } },
        { "heat", ORANGE, { "Breathing: too hot", "Respira: demasiado calor", "Respire : trop chaud", "Atmet: zu heiß" } },
        { "problem", PINK, { "Fast: problem, see the screen", "Rápido: problema, mira aquí",
                             "Rapide : problème, regarde ici", "Schnell: Problem, siehe hier" } },
    };
    char path[300], state[32] = "";
    snprintf(path, sizeof path, "%s/light", state_dir);
    read_line(path, state, sizeof state);
    if (!*state) return;
    snprintf(path, sizeof path, "%s/light-heat", state_dir);
    if (!access(path, F_OK)) strcpy(state, "heat");
    text(&F_SMALL, 134, 646, DIM, tr("Light of the PS5", "Luz de la PS5", "Lumière de la PS5", "Licht der PS5"), 370);
    for (size_t i = 0; i < sizeof lights / sizeof *lights; i++) {
        int y = 678 + (int)i * 30;
        box(134, y + 7, 14, 14, 7, lights[i].c, 255, 0);
        text(&F_SMALL, 162, y, strcmp(state, lights[i].state) ? GREY : WHITE, lights[i].name[language], 370);
    }
}

static void render_menu(void) {
    char s[300];
    int x, y, w, h;

    image(&P_EMBLEM, 76, 62);
    image(&P_WORD, 90, 526);
    centered(&F_SMALL, 76, 468, 588, GREY, "by Riky.ch  ·  v" VERSION);
    legend();

    struct timespec t;
    clock_gettime(CLOCK_BOOTTIME, &t);
    snprintf(s, sizeof s, "%s  %02ld:%02ld:%02ld", tr("Alive in RAM", "Vivo en la RAM", "Actif en RAM", "Aktiv im RAM"),
             t.tv_sec / 3600, t.tv_sec / 60 % 60, t.tv_sec % 60);
    box(110, 868, 400, 124, 18, CARD, 230, 0);
    box(134, 893, 14, 14, 7, GREEN, 255, 0);
    text(&F_SMALL, 162, 886, WHITE, s, 330);
    text(&F_SMALL, 134, 918, GREY, machine, 352);
    char left[32];
    int charging, battery = pad_battery(left, sizeof left, &charging);
    int low = battery >= 0 && battery <= 20 && !charging;
    if (battery >= 0) {
        snprintf(s, sizeof s, "%s %s", tr("Gamepad", "Mando", "Manette", "Controller"), left);
        const char *shown = text_width(&F_SMALL, s) > 200 ? left : s; /* two gamepads */
        text(&F_SMALL, 486 - text_width(&F_SMALL, shown), 918, charging ? GREEN : low ? ORANGE : GREY, shown, 200);
    }
    int degrees = temperature();
    if (degrees > 0) snprintf(s, sizeof s, "Linux %.40s  ·  %d °C", kernel, degrees);
    else snprintf(s, sizeof s, "Linux %.40s", kernel);
    text(&F_SMALL, 134, 950, degrees >= 80 ? RED : GREY, s, 352);

    text(&F_TITLE, PANEL_X, 76, WHITE, *opened ? tr("On this drive", "En este disco", "Sur ce disque", "Auf dem Laufwerk")
         : tr("Pick a system", "Elige un sistema", "Ton système", "System wählen"), PANEL_W - 750 - 20);
    int on_clock = !ask.open && focus == count + button_count + 1;
    clock_at(0, &x, &y, &w, &h);
    box(x, y, w, h, 14, on_clock ? CARD_ON : CARD, 230, 0);
    box(x, y, w, h, 14, CYAN, on_clock ? 255 : 120, on_clock ? 3 : 2);
    icon(&I_CLOCK, x + 18, y + 18, CYAN);
    text(&F_BOLD, x + 76, y + 7, WHITE, clock_text(place), w - 90);
    text(&F_SMALL, x + 76, y + 43, place < 0 ? CYAN : GREY, place >= 0 ? city(place)
         : tr("Choose your city", "Elige tu ciudad", "Choisis ta ville", "Stadt wählen"), w - 90);
    int on_language = !ask.open && focus == count + button_count;
    language_at(0, &x, &y, &w, &h);
    box(x, y, w * LANGUAGES, h, 14, CARD, 230, 0);
    for (int i = 0; i < LANGUAGES; i++) {
        int chosen = shown[i].language == language;
        language_at(i, &x, &y, &w, &h);
        if (chosen) box(x, y, w, h, 14, on_language ? CYAN : CARD_ON, 255, 0);
        centered(&F_SMALL, x, w, y + 13, !chosen ? GREY : on_language ? INK : WHITE, shown[i].name);
    }
    language_at(0, &x, &y, &w, &h);
    box(x, y, w * LANGUAGES, h, 14, on_language ? CYAN : EDGE, 255, 2);
    if (*message) {
        box(PANEL_X, 142, PANEL_W, 56, 12, CYAN, 36, 0);
        text(&F_SMALL, PANEL_X + 24, 156, WHITE, message, PANEL_W - 48);
    } else
        text(&F_TEXT, PANEL_X, 146, GREY, *opened ?
             tr("Each system keeps its own files and settings. Pick one.",
             "Cada sistema guarda sus propios archivos y ajustes. Elige uno.",
             "Chaque système garde ses fichiers et réglages. Choisis-en un.",
             "Jedes System behält eigene Dateien und Einstellungen. Wähle eines.") :
             tr("It runs on the PS5 kernel in RAM. Plug in a USB at any time.",
             "Corre con el kernel de PS5 en la RAM. Conecta un USB cuando quieras.",
             "Il utilise le noyau PS5 en RAM. Branche une clé USB quand tu veux.",
             "Läuft mit dem PS5-Kernel im RAM. USB jederzeit anschließen."), PANEL_W);

    if (!count) {
        box(PANEL_X, CARD_Y, PANEL_W, 300, 20, EDGE, 255, 2);
        icon(&I_DISK, PANEL_X + PANEL_W / 2 - 22, CARD_Y + 78, scanned ? DIM : CYAN);
        centered(&F_BOLD, PANEL_X, PANEL_W, CARD_Y + 146, WHITE,
                 scanned ? tr("No Linux drive connected",
             "No hay ningún disco con Linux",
             "Aucun disque avec Linux",
             "Kein Laufwerk mit Linux")
                         : tr("Looking for systems…",
             "Buscando sistemas…",
             "Recherche de systèmes…",
             "Suche nach Systemen…"));
        if (scanned)
            centered(&F_SMALL, PANEL_X, PANEL_W, CARD_Y + 192, GREY,
                     tr("Plug one in and it will show up here.",
             "Conecta uno y aparecerá aquí.",
             "Branches-en un et il apparaîtra ici.",
             "Schließe eines an, dann erscheint es hier."));
    }
    for (int i = scroll; i < count && i < scroll + VISIBLE; i++) {
        struct system *c = &systems[i];
        int on = !ask.open && focus == i, bx, by, bw, bh;
        card_at(i, &x, &y, &w, &h);
        box(x, y, w, h, 20, on ? CARD_ON : CARD, 240, 0);
        box(x, y, w, h, 20, on ? CYAN : EDGE, 255, on ? 3 : 2);
        int room = w - (c->subs ? c->ok ? 616 : 420 : c->ok ? 420 : 230);
        icon(icon_of(c), x + 34, y + 42, c->ok || c->box ? CYAN : DIM);
        text(&F_BOLD, x + 108, y + 26, c->ok || c->box ? WHITE : GREY, c->name, c->subs ? room : w - 420);
        text(&F_SMALL, x + 108, y + 72, GREY, c->detail, room);
        if (c->subs) {
            int lit = on && on_eject == 2;
            systems_at(i, &bx, &by, &bw, &bh);
            box(bx, by, bw, bh, 14, CYAN, lit ? 255 : 40, 0);
            centered(&F_BOLD, bx, bw, by + 12, lit ? INK : CYAN, tr("Systems", "Sistemas", "Systèmes", "Systeme"));
        }
        if (c->ok) {
            int lit = on && !on_eject;
            start_at(i, &bx, &by, &bw, &bh);
            box(bx, by, bw, bh, 14, CYAN, lit ? 255 : 40, 0);
            centered(&F_BOLD, bx, bw, by + 12, lit ? INK : CYAN, tr("Start", "Iniciar", "Démarrer", "Starten"));
        }
        if (has_part(c, 1)) {
            int lit = on && on_eject == 1;
            eject_at(i, &bx, &by, &bw, &bh);
            box(bx, by, bw, bh, 14, CYAN, lit ? 255 : 40, 0);
            icon(&I_EJECT, bx + 19, by + 14, lit ? INK : CYAN);
        }
    }
    if (count > VISIBLE) {
        int track = VISIBLE * CARD_STEP - 18;
        box(PANEL_X + PANEL_W + 20, CARD_Y, 8, track, 4, EDGE, 255, 0);
        box(PANEL_X + PANEL_W + 20, CARD_Y + track * scroll / count, 8, track * VISIBLE / count, 4, CYAN, 255, 0);
    }

    for (int i = 0; i < button_count; i++) {
        int on = !ask.open && focus == count + i;
        button_at(i, &x, &y, &w, &h);
        box(x, y, w, h, 18, on ? CARD_ON : CARD, 230, 0);
        box(x, y, w, h, 18, on ? CYAN : EDGE, 255, on ? 3 : 2);
        icon(buttons[i].icon, x + w / 2 - 22, y + 20, on ? CYAN : GREY);
        centered(&F_SMALL, x + 2, w - 4, y + 80, on ? WHITE : GREY, buttons[i].name[language]);
    }
    /* Say what the selected thing does. */
    const char *help;
    if (focus == count + button_count + 1) help = place < 0
        ? tr("Set the time: choose your city on a map", "Ajusta la hora: elige tu ciudad en un mapa",
             "Règle l'heure : choisis ta ville sur une carte", "Uhrzeit einstellen: wähle deine Stadt auf einer Karte")
        : tr("Local time. Press to change your city on a map", "Hora local. Pulsa para cambiar tu ciudad en un mapa",
             "Heure locale. Appuie pour changer de ville sur une carte", "Ortszeit. Drücke, um die Stadt auf einer Karte zu ändern");
    else if (focus == count + button_count) help = "Español  ·  English  ·  Français  ·  Deutsch";
    else if (focus >= count) help = buttons[focus - count].help[language];
    else if (on_eject == 2) help = tr("Opens the list of the systems that this drive holds",
             "Abre la lista de los sistemas que lleva este disco",
             "Ouvre la liste des systèmes que contient ce disque",
             "Öffnet die Liste der Systeme auf diesem Laufwerk");
    else if (on_eject) help = tr("Eject: stops the drive so that you can unplug it safely",
             "Expulsar: detiene el disco para que puedas desconectarlo sin riesgo",
             "Éjecter : arrête le disque pour le débrancher sans risque",
             "Auswerfen: stoppt das Laufwerk, damit du es sicher abziehen kannst");
    else if (systems[focus].ok) help = tr("Starts this system. Do not unplug its drive while it runs",
             "Inicia este sistema. No desconectes su disco mientras esté en uso",
             "Démarre ce système. Ne débranche pas son disque pendant l'utilisation",
             "Startet dieses System. Laufwerk während der Nutzung nicht abziehen");
    else if (systems[focus].sub) help = tr("This file cannot be started",
             "Este archivo no se puede iniciar",
             "Ce fichier ne peut pas démarrer",
             "Diese Datei kann nicht gestartet werden");
    else help = tr("This drive cannot be started",
             "Este disco no se puede iniciar",
             "Ce disque ne peut pas démarrer",
             "Dieses Laufwerk kann nicht gestartet werden");
    centered(&F_SMALL, PANEL_X, PANEL_W, 1012, GREY, help);
    if (low)
        centered(&F_SMALL, 76, 468, 1012, ORANGE, tr("Gamepad almost empty: plug in its cable",
             "Mando con poca pila: conecta su cable",
             "Manette presque vide : branche-la",
             "Controller fast leer: Kabel anstecken"));
    else if (ps5_pads > 0)
        centered(&F_SMALL, 76, 468, 1012, CYAN, tr("Stick: pointer  ·  × choose  ·  O back",
             "Stick: puntero  ·  × elige  ·  O vuelve",
             "Stick : pointeur  ·  × choisir  ·  O retour",
             "Stick: Zeiger  ·  × wählen  ·  O zurück"));
    else if (wireless && !pads)
        centered(&F_SMALL, 76, 468, 1012, CYAN, tr("Press PS: your gamepad is the mouse",
             "Presiona PS: el mando es tu ratón",
             "Touche PS : la manette fait souris",
             "PS drücken: Controller wird zur Maus"));
    else centered(&F_SMALL, 76, 468, 1012, DIM, tr("Mouse  ·  Arrows and Enter  ·  Gamepad",
             "Ratón  ·  Flechas y Enter  ·  Mando",
             "Souris  ·  Flèches et Entrée  ·  Manette",
             "Maus  ·  Pfeile und Enter  ·  Controller"));
}

static void render(void) {
    int x, y, w, h;
    memcpy(scene, back, sizeof scene);
    if (help_open) render_help(); else if (map_open) render_map(); else render_menu();
    if (ask.open) {
        for (int i = 0; i < W * H; i++) scene[i] = mix(scene[i], 0x02060b, 170);
        h = ask_h();
        x = (W - ASK_W) / 2; y = (H - h) / 2;
        box(x, y, ASK_W, h, 26, 0x0f2033, 255, 0);
        box(x, y, ASK_W, h, 26, CYAN, 255, 2);
        if (ask.icon) icon(ask.icon, x + 60, y + 48, CYAN);
        text(&F_TITLE, x + (ask.icon ? 128 : 60), y + 44, WHITE, ask.title, ASK_W - (ask.icon ? 188 : 120));
        paragraph(&F_TEXT, x + 60, y + 116, ASK_W - 120, GREY, ask.body, 1);
        for (int i = 0; i < ask.choices; i++) {
            int on = ask.choice == i;
            choice_at(i, &x, &y, &w, &h);
            box(x, y, w, h, 16, on ? CYAN : CARD, 255, 0);
            if (!on) box(x, y, w, h, 16, EDGE, 255, 2);
            centered(&F_BOLD, x, w, y + 20, on ? INK : WHITE, ask.labels[i]);
        }
    }
}

/* ---------- choices ---------- */

static void set_light(const char *what) {
    char command[64];
    snprintf(command, sizeof command, "/hypervenom/light %s 2>/dev/null", what);
    if (system(command)) return;
}

/* ---------- automatic start ---------- */

/* Counts down and starts one known system, chosen by the UUID of its filesystem.
 * Anything the user touches stops the clock, and then it is a plain question. */
static int auto_seconds, auto_left = -1; /* seconds to wait, 0 = off; -1: not counting */
static const char *auto_uuid = "";
static double auto_from, auto_until, auto_seen;
static char auto_action[128]; /* the only thing that the countdown may start */

static int auto_match(const struct system *s) {
    size_t key = strlen(s->key), uuid = strlen(auto_uuid);
    return s->ok && uuid >= 8 && key > uuid && s->key[key - uuid - 1] == '-' && !strcmp(s->key + key - uuid, auto_uuid);
}
static void auto_text(void) {
    char body[400];
    if (auto_left >= 0)
        snprintf(body, sizeof body, tr("It starts in %d seconds.\nTouch anything to stop the countdown.",
                 "Se inicia en %d segundos.\nToca cualquier botón para detener la cuenta.",
                 "Démarrage dans %d secondes.\nTouche n'importe quel bouton pour arrêter le compte à rebours.",
                 "Startet in %d Sekunden.\nEine beliebige Taste hält den Countdown an."), auto_left);
    else snprintf(body, sizeof body, "%s", tr("The countdown has stopped. There is no hurry.", "La cuenta se detuvo. Elige con calma.",
                 "Le compte à rebours est arrêté. Prends ton temps.", "Der Countdown ist angehalten. Lass dir Zeit."));
    snprintf(ask.body, sizeof ask.body, "%s", body);
}
/* The user is here: from now on, nothing starts by itself. */
static void touched(void) {
    auto_seconds = 0;
    if (auto_left < 0) return;
    auto_left = -1;
    auto_text();
    set_light("idle");
    dirty = 1;
}

static double calm; /* until then, ignore choices: the screen has just changed by itself */

/* ---------- work that does not close the menu ---------- */

/* Ejecting and looking for drives: lib/task does it while the menu stays on the
 * screen. Only one at a time, and nothing can be started meanwhile. */
static const char *task_command = "/hypervenom/task";
static pid_t task_pid;
static char task_next[3][64]; /* waiting for the scan to end: both open the drives */
static double task_limit, message_until;
static int busy(void) { return task_pid > 0 || **task_next; }

static void start_task(const char *what, const char *disk, const char *option, const char *text) {
    if (busy()) return;
    snprintf(task_next[0], sizeof *task_next, "%s", what);
    snprintf(task_next[1], sizeof *task_next, "%s", disk);
    snprintf(task_next[2], sizeof *task_next, "%s", option);
    snprintf(message, sizeof message, "%s", text);
    message_until = 0;
    task_limit = now() + 15; /* a scan may be stuck with a broken drive */
    dirty = 1;
}
static void eject(const char *disk, const char *option) {
    start_task("eject", disk, option, tr("Stopping the drive. Do not unplug it yet...", "Deteniendo el disco. No lo desconectes todavía...",
               "Arrêt du disque. Ne le débranche pas encore...", "Laufwerk wird gestoppt. Noch nicht abziehen..."));
}
static void look_for_drives(void) {
    start_task("detect", "", "", tr("Looking for USB drives, up to 20 seconds...", "Buscando discos USB, hasta 20 segundos...",
               "Recherche de disques USB, 20 secondes maximum...", "USB-Laufwerke werden gesucht, höchstens 20 Sekunden..."));
}

static void show_drive(const char *drive);
static void finish(const char *action) {
    if (busy()) return;
    if (!strncmp(action, "systems ", 8)) { show_drive(action + 8); return; } /* a screen of this menu */
    char path[300];
    snprintf(path, sizeof path, "%s/action", state_dir);
    FILE *f = fopen(path, "we");
    if (f) { fprintf(f, "%s\n", action); fclose(f); finished = 1; }
}

static void switch_language(int to) { /* a position in shown[] */
    char path[300];
    if (to < 0 || to >= LANGUAGES || to == shown_now()) return;
    language = shown[to].language;
    snprintf(path, sizeof path, "%s/language", state_dir);
    FILE *f = fopen(path, "we"); /* read by the scripts, see lib/lang */
    if (f) { fprintf(f, "%s\n", codes[language]); fclose(f); }
    *message = 0;
    scan_again = 1; /* the list of drives is text too */
    dirty = 1;
}

static void activate(void) {
    if (now() < calm) return;
    /* Moving around is fine while a drive stops, starting things is not. */
    if (busy() && !map_open && !help_open && (ask.open ? *ask.action : focus < count + button_count)) return;
    if (ask.open) {
        char todo[128];
        snprintf(todo, sizeof todo, "%s", ask.choice == 0 ? ask.action : ask.choice == 1 ? ask.other : "");
        ask.open = 0;
        if (*todo) finish(todo);
    } else if (help_open) {
        if (topic == topic_count) help_open = 0;
    } else if (map_open) {
        use_place();
    } else if (focus == count + button_count + 1) {
        open_map();
    } else if (focus < count) {
        struct system *s = &systems[focus];
        char action[128];
        snprintf(action, sizeof action, "cartridge %s", s->dev);
        if (on_eject == 2) show_drive(drive_of(s));
        else if (on_eject) eject(s->disk, "");
        else if (!s->ok) explain(s);
        else if (*s->own) ask_start(s, 0);
        else finish(action);
    } else if (focus - count == button_count) {
        switch_language((shown_now() + 1) % LANGUAGES);
    } else if (focus - count < button_count) {
        const char *a = buttons[focus - count].action;
        if (!strcmp(a, "poweroff"))
            open_question(tr("Power off the PS5?", "¿Apagar la PS5?", "Éteindre la PS5 ?", "PS5 ausschalten?"),
                          tr("To come back you will need to load Linux again from the PS5 system.",
             "Para volver tendrás que cargar Linux otra vez desde el sistema de la PS5.",
             "Pour revenir, il faudra relancer Linux depuis le système de la PS5.",
             "Danach musst du Linux erneut über das PS5-System laden."),
                          a, tr("Power off", "Apagar", "Éteindre", "Ausschalten"), tr("Cancel", "Cancelar", "Annuler", "Abbrechen"), 1);
        else if (!strcmp(a, "reboot"))
            open_question(tr("Restart the PS5?", "¿Reiniciar la PS5?", "Redémarrer la PS5 ?", "PS5 neu starten?"),
                          tr("The PS5 goes back to its own system. You will need to load Linux again.",
             "La PS5 volverá a su propio sistema. Tendrás que cargar Linux otra vez.",
             "La PS5 reviendra à son propre système. Il faudra relancer Linux.",
             "Die PS5 kehrt zu ihrem eigenen System zurück. Du musst Linux erneut laden."),
                          a, tr("Restart", "Reiniciar", "Redémarrer", "Neu starten"), tr("Cancel", "Cancelar", "Annuler", "Abbrechen"), 1);
        else if (!strcmp(a, "shell") && !keyboards)
            snprintf(message, sizeof message, "%s", tr("The terminal needs a keyboard. Plug one in and try again.",
             "El terminal necesita un teclado. Conecta uno y vuelve a intentarlo.",
             "Le terminal a besoin d'un clavier. Branches-en un et réessaie.",
             "Das Terminal braucht eine Tastatur. Schließe eine an und versuche es erneut."));
        else if (!strcmp(a, "detect")) look_for_drives();
        else if (!strcmp(a, "back")) show_drive("");
        else if (!strcmp(a, "help")) open_help();
        else finish(a);
    }
    dirty = 1;
}

static void keep_visible(void) {
    if (focus >= count) on_eject = 0;
    else if (!has_part(&systems[focus], on_eject)) on_eject = systems[focus].box ? 2 : 0;
    if (focus < count) {
        if (focus < scroll) scroll = focus;
        if (focus >= scroll + VISIBLE) scroll = focus - VISIBLE + 1;
    }
    if (scroll > count - VISIBLE) scroll = count - VISIBLE;
    if (scroll < 0) scroll = 0;
}

static void move(int dx, int dy) {
    dirty = 1;
    if (ask.open) {
        int to = ask.choice + (dx ? dx : dy);
        if (to >= 0 && to < ask.choices) ask.choice = to;
        return;
    }
    if (help_open) { choose_topic(topic + (dy ? dy : dx)); return; }
    if (map_open) { pick_towards(dx, dy); return; }
    if (focus == count + button_count + 1) { /* the clock, left of the languages */
        if (dy > 0) focus = count ? scroll : count + last_button;
        else if (dx > 0) focus = count + button_count;
    } else if (focus == count + button_count) {
        if (dy < 0 || (dx < 0 && !shown_now())) focus = count + button_count + 1;
        else if (dy > 0) focus = count ? scroll : count + last_button;
        else if (dx) switch_language(shown_now() + dx);
    } else if (focus >= count) {
        int b = focus - count + dx;
        if (b >= 0 && b < button_count) focus = count + b;
        last_button = focus - count;
        if (dy < 0) focus = count ? count - 1 : count + button_count;
    } else if (dx) {
        for (int to = on_eject + dx; to >= 0 && to <= 2; to += dx)
            if (has_part(&systems[focus], to)) { on_eject = to; break; }
    } else if (dy) {
        if (focus + dy >= count) focus = count + last_button;
        else if (focus + dy >= 0) focus += dy;
        else focus = count + button_count;
    }
    keep_visible();
}

static void cancel(void) {
    if (ask.open) ask.open = 0;
    else if (help_open) help_open = 0;
    else if (map_open) map_open = 0;
    else if (*opened) show_drive("");
    else *message = 0;
    dirty = 1;
}

static void key(int code) {
    switch (code) {
    case KEY_UP: case BTN_DPAD_UP: move(0, -1); break;
    case KEY_DOWN: case BTN_DPAD_DOWN: move(0, 1); break;
    case KEY_LEFT: case BTN_DPAD_LEFT: move(-1, 0); break;
    case KEY_RIGHT: case BTN_DPAD_RIGHT: move(1, 0); break;
    case KEY_TAB:
        if (ask.open) ask.choice = (ask.choice + 1) % ask.choices;
        else if (help_open) choose_topic((topic + 1) % (topic_count + 1));
        else if (!map_open) { focus = (focus + 1) % (count + button_count + 2); keep_visible(); }
        dirty = 1; break;
    case KEY_ENTER: case KEY_KPENTER: case KEY_SPACE: case BTN_SOUTH: activate(); break;
    case KEY_ESC: case KEY_BACKSPACE: case BTN_EAST: cancel(); break;
    case KEY_POWER:
        if (ask.open) break;
        map_open = help_open = 0;
        if (*opened) show_drive("");
        for (int i = 0; i < button_count; i++)
            if (!strcmp(buttons[i].action, "poweroff")) focus = count + i;
        activate(); break;
    }
}

/* ---------- input devices ---------- */

struct rest { char address[24]; int ref[8]; }; /* see rest_look */
struct input { int fd, mouse, pad, ps5, touchpad, keyboard, effect, min[2], max[2]; double tilt[2]; char name[32]; struct rest rest; };
static struct input inputs[MAX_INPUTS];
static int input_count;
static int pressed_on = -1;

#define BIT(array, bit) (array[(bit) / 8] >> ((bit) % 8) & 1)

/* A DualSense or DualSense Edge, on a cable or over Bluetooth. Reading it changes nothing
 * in it: it stays paired with its console. The menu never pairs (see lib/bluetooth). */
static int is_ps5_pad(int fd) {
    struct input_id id = {0};
    return !ioctl(fd, EVIOCGID, &id) && (id.bustype == BUS_USB || id.bustype == BUS_BLUETOOTH) && id.vendor == 0x054c &&
        (id.product == 0x0ce6 || id.product == 0x0df2);
}

/* -1 without rumble. Virtual gamepads are left alone: the program behind one may not answer. */
static int load_effect(int fd, const char *event, int milliseconds, int strong, int weak) {
    char link[300], real[4096];
    uint8_t ff[FF_MAX / 8 + 1] = {0};
    snprintf(link, sizeof link, "/sys/class/input/%.32s", event);
    if (!realpath(link, real) || strstr(real, "/virtual/")) return -1;
    if (ioctl(fd, EVIOCGBIT(EV_FF, sizeof ff), ff) < 0 || !BIT(ff, FF_RUMBLE)) return -1;
    struct ff_effect effect = { .type = FF_RUMBLE, .id = -1, .replay.length = milliseconds,
                                .u.rumble = { .strong_magnitude = strong, .weak_magnitude = weak } };
    return ioctl(fd, EVIOCSFF, &effect) < 0 ? -1 : effect.id;
}

/* ---------- gamepads that nobody uses ---------- */

/* A wireless gamepad without a touch for 10 minutes is turned off, to save its battery: its PS
 * button brings it back. hypervenom.pad-sleep=MINUTES changes that, 0 never turns it off.
 * The state is asked instead of waiting for events: a program may keep those for itself. */
static int pad_sleep = 600;
static struct { char address[24]; double last; } resting[8];

static void pad_used(const char *address) {
    int at = -1;
    if (!*address) return;
    for (int i = 0; i < 8; i++) {
        if (!strcmp(resting[i].address, address)) { at = i; break; }
        if (at < 0 && !*resting[i].address) at = i;
    }
    if (at < 0) return;
    snprintf(resting[at].address, sizeof resting[at].address, "%s", address);
    resting[at].last = now();
}

/* A wireless DualSense that vds shows as if it were on a cable (see lib/bluetooth).
 * Gives the folder of its virtual USB device, ".../vds_hcd.0/usb6/6-1". */
static int through_vds(int fd, char *usb) {
    struct stat st;
    char link[64], real[4096];
    if (fstat(fd, &st)) return 0;
    snprintf(link, sizeof link, "/sys/dev/char/%u:%u", major(st.st_rdev), minor(st.st_rdev));
    char *at = realpath(link, real) ? strstr(real, "/vds_hcd.") : NULL;
    for (int i = 0; at && i < 3; i++) at = strchr(at + 1, '/');
    if (!at) return 0;
    *at = 0;
    if (usb) snprintf(usb, 256, "%.255s", real);
    return 1;
}

static void write_line(const char *file, const char *text) {
    int fd = open(file, O_WRONLY | O_CLOEXEC);
    if (fd < 0) return;
    if (write(fd, text, strlen(text)) < 0) { /* looked at again in the next turn */ }
    close(fd);
}

/* The sound card of a wireless DualSense exists only while headphones are plugged into it:
 * so the sound of any system goes to them by itself, and back to the TV without them. */
static void headphones(void) {
    DIR *d = opendir("/dev/input");
    struct dirent *e;
    while (d && (e = readdir(d))) {
        char path[300], usb[256], file[400], now_[8] = "", class[8] = "", address[24] = "";
        uint8_t has[SW_MAX / 8 + 1] = {0}, on[SW_MAX / 8 + 1] = {0};
        if (strncmp(e->d_name, "event", 5)) continue;
        snprintf(path, sizeof path, "/dev/input/%s", e->d_name);
        int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) continue;
        if (ioctl(fd, EVIOCGBIT(EV_SW, sizeof has), has) >= 0 && BIT(has, SW_HEADPHONE_INSERT) && through_vds(fd, usb) &&
            ioctl(fd, EVIOCGSW(sizeof on), on) >= 0) {
            int plugged = BIT(on, SW_HEADPHONE_INSERT);
            /* Listening counts as using the gamepad: it must not turn itself off. */
            if (plugged && ioctl(fd, EVIOCGUNIQ(sizeof address - 1), address) >= 0) pad_used(address);
            char *name = strrchr(usb, '/') + 1;
            snprintf(file, sizeof file, "%s/%s:1.0/authorized", usb, name);
            read_line(file, now_, sizeof now_);
            if (*now_ && (*now_ == '1') != plugged) {
                /* Control, speaker and microphone go together, or the card comes back empty.
                 * The control part is the last one back: the driver starts with it. */
                for (int part = 2; part >= 0; part--) {
                    snprintf(file, sizeof file, "%s/%s:1.%d/bInterfaceClass", usb, name, part);
                    read_line(file, class, sizeof class);
                    snprintf(file, sizeof file, "%s/%s:1.%d/authorized", usb, name, part);
                    if (!strcmp(class, "01")) write_line(file, plugged ? "1" : "0");
                }
                snprintf(file, sizeof file, "%s:1.0", name);
                if (plugged) write_line("/sys/bus/usb/drivers_probe", file);
            }
        }
        close(fd);
    }
    if (d) closedir(d);
}

/* The buttons and sticks and the touchpad are two devices with the same address. */
static void rest_begin(struct rest *r, int fd) {
    struct input_id id = {0};
    memset(r, 0, sizeof *r);
    if (ioctl(fd, EVIOCGID, &id) || id.vendor != 0x054c || (id.bustype != BUS_BLUETOOTH && !through_vds(fd, NULL))) return;
    if (ioctl(fd, EVIOCGUNIQ(sizeof r->address - 1), r->address) < 0) *r->address = 0;
    pad_used(r->address);
}

static void rest_look(struct rest *r, int fd) {
    static const int axes[8] = { ABS_X, ABS_Y, ABS_Z, ABS_RX, ABS_RY, ABS_RZ, ABS_HAT0X, ABS_HAT0Y };
    uint8_t keys[KEY_MAX / 8 + 1] = {0};
    int used = 0;
    if (!*r->address) return;
    if (ioctl(fd, EVIOCGKEY(sizeof keys), keys) >= 0) for (size_t i = 0; i < sizeof keys; i++) used |= keys[i];
    for (int i = 0; i < 8; i++) {
        struct input_absinfo a = {0};
        if (ioctl(fd, EVIOCGABS(axes[i]), &a)) continue;
        /* A worn stick trembles: only a real move counts. */
        if (abs(a.value - r->ref[i]) > (a.maximum - a.minimum) / 20) { r->ref[i] = a.value; used = 1; }
    }
    if (used) pad_used(r->address);
}

/* Closes the Bluetooth link of a gamepad, and the DualSense turns itself off. Straight to
 * the adapter: the system that runs has its own BlueZ. */
static int pad_off(const char *address) {
    unsigned b[6];
    struct { uint16_t device, count; struct { uint16_t handle; uint8_t address[6], type, out; uint16_t state; uint32_t mode; } c[16]; } list;
    int done = 0;
    if (sscanf(address, "%x:%x:%x:%x:%x:%x", b, b + 1, b + 2, b + 3, b + 4, b + 5) != 6) return 0;
    for (int device = 0; device < 4 && !done; device++) {
        struct { uint16_t family, device, channel; } where = { 31, device, 0 };
        int fd = socket(31 /* AF_BLUETOOTH */, SOCK_RAW | SOCK_CLOEXEC, 1 /* BTPROTO_HCI */);
        if (fd < 0) return 0;
        memset(&list, 0, sizeof list);
        list.device = device; list.count = 16;
        if (!ioctl(fd, _IOR('H', 212, int), &list) && !bind(fd, (struct sockaddr *)&where, sizeof where)) /* HCIGETCONNLIST */
            for (int i = 0; i < list.count && i < 16; i++) {
                int same = 1;
                for (int k = 0; k < 6; k++) same &= list.c[i].address[k] == b[5 - k];
                /* HCI_Disconnect, because the user ended it */
                uint8_t command[] = { 1, 0x06, 0x04, 3, list.c[i].handle & 255, list.c[i].handle >> 8, 0x13 };
                if (same) done |= write(fd, command, sizeof command) == sizeof command;
            }
        close(fd);
    }
    return done;
}

static void rest_step(void) {
    for (int i = 0; i < 8; i++) {
        if (!*resting[i].address || !pad_sleep || now() - resting[i].last < pad_sleep) continue;
        pad_off(resting[i].address);
        *resting[i].address = 0; /* it counts again when it comes back */
    }
}

static void read_pad_sleep(void) {
    char line[4096] = "";
    read_line("/proc/cmdline", line, sizeof line);
    char *at = strstr(line, "hypervenom.pad-sleep=");
    if (at) pad_sleep = atoi(at + 21) * 60;
}

static int known(const char *name) {
    for (int i = 0; i < input_count; i++) if (!strcmp(inputs[i].name, name)) return 1;
    return 0;
}

static void find_inputs(void) {
    DIR *d = opendir("/dev/input");
    struct dirent *e;
    while (d && (e = readdir(d)) && input_count < MAX_INPUTS) {
        char path[300];
        uint8_t keys[KEY_MAX / 8 + 1] = {0}, rel[REL_MAX / 8 + 1] = {0};
        if (strncmp(e->d_name, "event", 5) || strlen(e->d_name) > 20 || known(e->d_name)) continue;
        snprintf(path, sizeof path, "/dev/input/%s", e->d_name);
        struct input in = { .fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC) };
        if (in.fd < 0) continue;
        ioctl(in.fd, EVIOCGBIT(EV_KEY, sizeof keys), keys);
        ioctl(in.fd, EVIOCGBIT(EV_REL, sizeof rel), rel);
        in.mouse = BIT(rel, REL_X) && BIT(keys, BTN_LEFT);
        in.pad = BIT(keys, BTN_SOUTH);
        in.touchpad = !in.pad && BIT(keys, BTN_TOUCH) && is_ps5_pad(in.fd);
        if (!in.mouse && !in.pad && !in.touchpad && !BIT(keys, KEY_ENTER) && !BIT(keys, KEY_POWER)) {
            close(in.fd);
            continue;
        }
        in.keyboard = BIT(keys, KEY_ENTER) && BIT(keys, KEY_A);
        keyboards += in.keyboard;
        if (in.pad) {
            in.ps5 = is_ps5_pad(in.fd);
            int both = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC); /* writing is for the rumble */
            if (both >= 0) { close(in.fd); in.fd = both; }
            in.effect = both < 0 ? -1 : load_effect(in.fd, e->d_name, 30, 0, 0x6000);
            ps5_pads += in.ps5; pads++;
            struct input_absinfo x = {0}, y = {0};
            ioctl(in.fd, EVIOCGABS(ABS_X), &x);
            ioctl(in.fd, EVIOCGABS(ABS_Y), &y);
            in.min[0] = x.minimum; in.max[0] = x.maximum;
            in.min[1] = y.minimum; in.max[1] = y.maximum;
        }
        rest_begin(&in.rest, in.fd);
        /* Keep the keystrokes away from the console behind. Undone on close. */
        ioctl(in.fd, EVIOCGRAB, 1);
        snprintf(in.name, sizeof in.name, "%s", e->d_name);
        inputs[input_count++] = in;
    }
    if (d) closedir(d);
}

static void point(void) {
    int at = under_mouse();
    if (at < 0) return;
    if (ask.open) { if (ask.choice != at) { ask.choice = at; dirty = 1; } }
    else if (!map_open && !help_open) {
        int eject = at >= count ? 0 : has_part(&systems[at], 1) && inside(eject_at, at) ? 1
                  : systems[at].box || (systems[at].subs && inside(systems_at, at)) ? 2 : 0;
        if (focus != at || on_eject != eject) dirty = 1;
        focus = at; on_eject = eject;
        if (at >= count && at < count + button_count) last_button = at - count;
    }
}

static double pointer_x = W / 2, pointer_y = H / 2; /* with fractions, for slow sticks */
static int by_stick; /* the last move was with a stick: the cross button clicks */

/* How far a stick is tilted, -1 to 1. Worn sticks never rest quite in the middle. */
static double tilt(int value, int min, int max) {
    const double dead = .18;
    if (min >= max) return 0;
    double t = (2. * value - min - max) / (max - min);
    if (t > -dead && t < dead) return 0;
    t = (t < 0 ? t + dead : t - dead) / (1 - dead);
    return t < -1 ? -1 : t > 1 ? 1 : t;
}

static int tilted(void) {
    for (int i = 0; i < input_count; i++) if (inputs[i].tilt[0] != 0 || inputs[i].tilt[1] != 0) return 1;
    return 0;
}

/* The left stick of any gamepad moves the pointer, faster the more it is tilted. */
static void move_pointer(double seconds) {
    double x = 0, y = 0;
    if (seconds > .05) seconds = .05;
    for (int i = 0; i < input_count; i++) {
        double tx = inputs[i].tilt[0], ty = inputs[i].tilt[1];
        x += tx * (tx < 0 ? -tx : tx); y += ty * (ty < 0 ? -ty : ty);
    }
    if (x == 0 && y == 0) return;
    if ((int)pointer_x != mouse_x) pointer_x = mouse_x; /* a real mouse moved it */
    if ((int)pointer_y != mouse_y) pointer_y = mouse_y;
    pointer_x += x * 1300 * seconds; pointer_y += y * 1300 * seconds;
    if (pointer_x < 0) pointer_x = 0;
    if (pointer_y < 0) pointer_y = 0;
    if (pointer_x > W - 1) pointer_x = W - 1;
    if (pointer_y > H - 1) pointer_y = H - 1;
    mouse_x = pointer_x; mouse_y = pointer_y;
    mouse_seen = by_stick = 1;
    point();
}

static int language_under_mouse(void) {
    for (int i = 0; !ask.open && !map_open && !help_open && i < LANGUAGES; i++) if (inside(language_at, i)) return i;
    return -1;
}

/* The cross button after moving the pointer with the stick. */
static void pad_click(void) {
    int at = under_mouse(), to = language_under_mouse();
    if (at < 0) return;
    point();
    if (to >= 0) switch_language(to);
    else if (help_open && !ask.open) { choose_topic(at); if (at == topic_count) help_open = 0; dirty = 1; }
    else if (map_open && !ask.open) { map_click(at); dirty = 1; }
    else activate();
}

static void scroll_by(int cards) {
    if (ask.open || map_open || help_open || count <= VISIBLE) return;
    scroll += cards;
    if (scroll > count - VISIBLE) scroll = count - VISIBLE;
    if (scroll < 0) scroll = 0;
    dirty = 1;
}

static void mouse_button(int down) {
    mouse_seen = 1;
    by_stick = 0;
    int at = under_mouse();
    if (down) { pressed_on = at; point(); }
    else if (at >= 0 && at == pressed_on) {
        /* On a card, only its buttons act: a stray click must not start anything. */
        int to = language_under_mouse();
        if (to >= 0) switch_language(to);
        else if (help_open && !ask.open) { choose_topic(at); if (at == topic_count) help_open = 0; dirty = 1; }
        else if (map_open && !ask.open) { map_click(at); dirty = 1; }
        else if (ask.open || at >= count || on_eject || !systems[at].ok || inside(start_at, at)) activate();
    }
    if (!down) pressed_on = -1;
}

/* The touchpad of the DualSense works as the one of a laptop: a finger moves the pointer,
 * a tap or a press clicks, and two fingers drag the list (in the help, the topics). */
static void touch(struct input *in, const struct input_event *e) {
    static int last[2], fingers, travelled, dragged;
    static double since;
    const int step = 160; /* between two cards. The pad is 1920 x 1080 */
    if (e->type == EV_KEY && e->code == BTN_LEFT) {
        touched(); mouse_button(e->value); travelled = 1000; /* not a tap as well */
    } else if (e->type == EV_KEY && e->code == BTN_TOUCH) {
        last[0] = last[1] = -1; dragged = 0;
        if (e->value) { fingers = 1; travelled = 0; since = now(); }
        else if (fingers == 1 && travelled < 40 && now() - since < .25) { touched(); mouse_button(1); mouse_button(0); }
    } else if (e->type == EV_KEY && e->code == BTN_TOOL_DOUBLETAP) {
        last[0] = last[1] = -1; dragged = 0; travelled = 1000;
        fingers = e->value ? 2 : 1;
    } else if (e->type == EV_ABS && (e->code == ABS_X || e->code == ABS_Y)) {
        int axis = e->code == ABS_Y, by = last[axis] < 0 ? 0 : e->value - last[axis];
        last[axis] = e->value;
        if (!by) return;
        travelled += abs(by);
        if (fingers == 2) {
            if (!axis) return;
            dragged -= by;
            int cards = dragged / step;
            if (!cards) return;
            dragged -= cards * step;
            touched();
            if (help_open && !ask.open) key(cards > 0 ? KEY_DOWN : KEY_UP); else scroll_by(cards);
        } else if (travelled >= 12) { /* a resting finger trembles */
            int *at = axis ? &mouse_y : &mouse_x, end = axis ? H : W;
            *at += by;
            if (*at < 0) *at = 0;
            if (*at >= end) *at = end - 1;
            touched();
            mouse_seen = by_stick = 1; /* the cross button clicks too */
            point();
        }
    }
    (void)in;
}

static void react(struct input *in, const struct input_event *e) {
    if (in->touchpad) { touch(in, e); return; }
    if ((e->type == EV_KEY && e->value) || (e->type == EV_REL && in->mouse) ||
        (e->type == EV_ABS && in->pad && (
            ((e->code == ABS_HAT0X || e->code == ABS_HAT0Y) && e->value) ||
            (e->code == ABS_X && tilt(e->value, in->min[0], in->max[0]) != 0) ||
            (e->code == ABS_Y && tilt(e->value, in->min[1], in->max[1]) != 0)))) touched();
    if (e->type == EV_REL && in->mouse) {
        if (e->code == REL_X) mouse_x += e->value;
        else if (e->code == REL_Y) mouse_y += e->value;
        else if (e->code == REL_WHEEL) scroll_by(-e->value);
        else return;
        if (mouse_x < 0) mouse_x = 0;
        if (mouse_y < 0) mouse_y = 0;
        if (mouse_x >= W) mouse_x = W - 1;
        if (mouse_y >= H) mouse_y = H - 1;
        mouse_seen = 1;
        point();
    } else if (e->type == EV_KEY && e->code == BTN_LEFT && in->mouse) {
        mouse_button(e->value);
    } else if (e->type == EV_KEY && e->value) { /* 2 = held key: only repeat arrows */
        if (e->value == 1 && e->code == BTN_SOUTH && by_stick) { pad_click(); return; }
        if (e->code != BTN_EAST) by_stick = 0;
        if (e->value == 1 || (e->code >= KEY_UP && e->code <= KEY_DOWN)) key(e->code);
    } else if (e->type == EV_ABS && in->pad) {
        if (e->code == ABS_X) in->tilt[0] = tilt(e->value, in->min[0], in->max[0]);
        else if (e->code == ABS_Y) in->tilt[1] = tilt(e->value, in->min[1], in->max[1]);
        else if (e->code == ABS_HAT0X && e->value) { by_stick = 0; move(e->value < 0 ? -1 : 1, 0); }
        else if (e->code == ABS_HAT0Y && e->value) { by_stick = 0; move(0, e->value < 0 ? -1 : 1); }
    }
}

/* A soft tick in the gamepad when the selection moves. */
static void handle(struct input *in, const struct input_event *e) {
    if (e->type == EV_KEY) pad_used(in->rest.address);
    int before = ask.open ? -1 - ask.choice : focus * 3 + on_eject;
    react(in, e);
    if (!in->pad || in->effect < 0 || before == (ask.open ? -1 - ask.choice : focus * 3 + on_eject)) return;
    struct input_event tick = { .type = EV_FF, .code = in->effect, .value = 1 };
    if (write(in->fd, &tick, sizeof tick) < 0) in->effect = -1;
}

/* ---------- drives ---------- */

static int scan_fd = -1;
static pid_t scan_pid;
static char scan_text[49152];
static size_t scan_size;
static double scan_after;
static char partitions[8192];

static void watch_partitions(void) {
    char seen[sizeof partitions] = "", line[256];
    size_t n = 0;
    FILE *f = fopen(partitions_file, "re");
    if (!f) return;
    while (fgets(line, sizeof line, f)) {
        size_t size = strlen(line);
        if (strstr(line, "loop") || strstr(line, "ram") || n + size >= sizeof seen) continue;
        memcpy(seen + n, line, size + 1); n += size;
    }
    fclose(f);
    if (strcmp(seen, partitions)) {
        strcpy(partitions, seen);
        scan_again = 1; scan_after = now() + .8; /* let the drive settle */
    }
}

static void start_scan(void) {
    int p[2];
    if (pipe2(p, O_CLOEXEC)) return;
    scan_pid = fork();
    if (scan_pid == 0) {
        dup2(p[1], 1);
        execl("/bin/sh", "sh", scan_command, (char *)NULL);
        _exit(127);
    }
    close(p[1]);
    if (scan_pid < 0) { close(p[0]); return; }
    scan_fd = p[0]; scan_size = 0; scan_again = 0;
    fcntl(scan_fd, F_SETFL, O_NONBLOCK);
}

/* The drive that HyperVenom started from, if there is nothing else to start on it
 * (lib/log finds it). It is all in RAM by then, so the drive is ejected once, by
 * itself, to leave its port free for another one. */
static int is_own(const struct system *s) {
    char path[300], disk[32] = "";
    snprintf(path, sizeof path, "%s/own-drive", state_dir);
    read_line(path, disk, sizeof disk);
    if (!*disk || !s->plain || strcmp(disk, s->disk)) return 0;
    snprintf(path, sizeof path, "%s/own-ejected", state_dir);
    return access(path, F_OK) != 0;
}
static void own_step(void) {
    char path[300];
    if (!scanned || busy() || scan_fd >= 0 || scan_again) return;
    snprintf(path, sizeof path, "%s/hardware-done", state_dir); /* the last files and the log */
    if (access(path, F_OK)) return;
    for (int i = 0; i < count; i++) if (is_own(&systems[i])) {
        snprintf(path, sizeof path, "%s/own-ejected", state_dir);
        int fd = open(path, O_WRONLY | O_CREAT | O_CLOEXEC, 0644);
        if (fd < 0) return; /* or it would try for ever */
        close(fd);
        eject(systems[i].disk, "--own");
        return;
    }
}

/* Fills found[] with what belongs on the screen: the drives, or the systems inside
 * the opened one. A drive is one card, with the button to open it. */
static int choose_rows(void) {
    int n = 0;
    for (int i = 0; i < row_count && n < MAX_SYSTEMS; i++) {
        const struct system *r = &rows[i];
        if (*opened) {
            if (r->sub && !strcmp(drive_of(r), opened)) found[n++] = *r;
            continue;
        }
        if (r->sub) continue;
        char drive[64];
        int inside_it = 0, has_card = 0;
        snprintf(drive, sizeof drive, "%s", drive_of(r));
        for (int k = 0; k < row_count; k++) {
            if (k == i || strcmp(drive_of(&rows[k]), drive)) continue;
            if (rows[k].sub) inside_it++;
            else if (!rows[k].box || k < i) has_card = 1;
        }
        if (r->box && has_card) continue; /* the card of its other system has the button */
        for (int k = 0; k < n; k++) if (found[k].subs && !strcmp(drive_of(&found[k]), drive)) inside_it = 0;
        found[n] = *r;
        found[n++].subs = inside_it;
    }
    return n;
}

/* Opens the screen with the systems inside a drive; empty: back to the drives. */
static void show_drive(const char *drive) {
    char from[32];
    snprintf(from, sizeof from, "%s", opened);
    snprintf(opened, sizeof opened, "%s", drive);
    count = choose_rows();
    if (*opened && !count) { *opened = 0; count = choose_rows(); }
    memcpy(systems, found, sizeof systems);
    button_count = *opened ? 1 : main_count;
    if (*opened) buttons[0] = (struct button){ "back", &I_AGAIN,
        { "Back", "Volver", "Retour", "Zurück" },
        { "Back to the list of drives", "Vuelve a la lista de discos", "Retour à la liste des disques", "Zurück zur Liste der Laufwerke" } };
    else memcpy(buttons, main_buttons, sizeof buttons);
    focus = last_button = scroll = on_eject = 0;
    for (int i = 0; !*opened && i < count; i++)
        if (systems[i].subs && !strcmp(drive_of(&systems[i]), from)) { focus = i; on_eject = 2; }
    keep_visible();
    *message = 0;
    calm = now() + .3; /* the same press must not choose something here */
    dirty = 1;
}

/* The system that has to start by itself may be inside a drive. */
static const struct system *auto_inside(void) {
    const struct system *which = NULL;
    for (int i = 0; i < row_count; i++) if (rows[i].sub && auto_match(&rows[i])) {
        if (which) return NULL;
        which = &rows[i];
    }
    return which;
}

static void use_scan(void) {
    int n = 0;
    char *save, *line = strtok_r(scan_text, "\n", &save);
    memset(rows, 0, sizeof rows);
    for (; line && n < MAX_ROWS; line = strtok_r(NULL, "\n", &save)) {
        char *field[7];
        int i = 0;
        for (; i < 7 && line; i++) field[i] = strsep(&line, "\t");
        if (i < 6) continue; /* state, device, key, name, detail, disk, kernel (optional) */
        struct system *s = &rows[n++];
        s->sub = !strncmp(field[0], "sub", 3);
        s->box = !strcmp(field[0], "box");
        s->ok = !strcmp(field[0], "ok") || !strcmp(field[0], "sub");
        s->plain = !strcmp(field[0], "disk");
        s->windows = !strcmp(field[0], "win");
        s->twin = !strcmp(field[0], "twin");
        snprintf(s->disk, sizeof s->disk, "%s", strcmp(field[5], "-") ? field[5] : "");
        snprintf(s->own, sizeof s->own, "%s", i > 6 && strcmp(field[6], "-") ? field[6] : "");
        snprintf(s->dev, sizeof s->dev, "%s", field[1]);
        snprintf(s->key, sizeof s->key, "%s", field[2]);
        snprintf(s->name, sizeof s->name, "%s", field[3]);
        snprintf(s->detail, sizeof s->detail, "%s", field[4]);
    }
    row_count = n;
    n = choose_rows();
    /* The opened drive is gone: back to the others. */
    if (*opened && !n) { ask.open = 0; show_drive(""); return; }
    int fresh = -1, new_ok = 0, new_twin = -1, first_ok = -1, auto_new = 0; /* auto_new: a new one starts by itself */
    for (int i = 0; scanned && i < n; i++) {
        int old = 0;
        for (int j = 0; j < count; j++) old |= !strcmp(found[i].key, systems[j].key);
        if (old || *opened || is_own(&found[i])) continue; /* no news: it is about to be ejected */
        if (found[i].ok && !new_ok++) first_ok = i;
        if (found[i].twin && new_twin < 0) new_twin = i;
        auto_new |= auto_seconds && (auto_match(&found[i]) || (found[i].subs && auto_inside()));
        /* The most useful news first: a system, then anything else, then a plain drive. */
        if (fresh < 0 || (!found[fresh].ok && (found[i].ok || found[i].box)) || (found[fresh].plain && !found[i].plain)) fresh = i;
    }
    /* Several systems at once come first, then twins (a danger), then the rest. */
    if (new_ok > 1) fresh = first_ok;
    else if (new_twin >= 0) fresh = new_twin;
    /* Keep the focus on the same thing although the list changes. */
    int button = focus - count, was_empty = !count, to = 0;
    if (button < 0) {
        for (int i = 0; i < n; i++) if (!strcmp(found[i].key, systems[focus].key)) to = i;
        focus = to;
    } else focus = was_empty && !scanned ? 0 : n + button;
    memcpy(systems, found, sizeof systems);
    count = n; scanned = 1;

    /* A question about a drive that is gone makes no sense any more. */
    if (ask.open && *ask.key) {
        int here = 0;
        for (int i = 0; i < n; i++) here |= !strcmp(ask.key, systems[i].key);
        /* A drive that was fine and is now a twin must not be started by an old question. */
        if (here && !strncmp(ask.action, "cartridge ", 10))
            for (int i = 0; i < n; i++) if (!strcmp(ask.key, systems[i].key) && !systems[i].ok) here = 0;
        if (!here) {
            ask.open = 0; calm = now() + .8;
            /* Before another question takes its place: the countdown was only for that drive. */
            if (auto_left >= 0) { auto_left = -1; auto_seconds = 0; set_light("idle"); }
        }
    }
    if (fresh >= 0 && !ask.open && !(auto_seconds && (new_ok > 1 ? auto_new : auto_match(&systems[fresh]) || (systems[fresh].subs && auto_inside())))) {
        struct system *s = &systems[fresh];
        char title[160], body[400];
        focus = fresh; on_eject = 0;
        snprintf(title, sizeof title, "%s", s->name);
        if (new_ok > 1) {
            snprintf(title, sizeof title, tr("%d drives detected", "Se detectaron %d discos", "%d disques détectés", "%d Laufwerke erkannt"), new_ok);
            snprintf(body, sizeof body, "%s", tr("Pick the one to start from the list. Nothing starts until you choose it.",
                     "Elige en la lista el que quieres iniciar. No se inicia nada hasta que lo elijas.",
                     "Choisis dans la liste celui à démarrer. Rien ne démarre tant que tu n'as pas choisi.",
                     "Wähle in der Liste das Laufwerk zum Starten. Es startet nichts, bevor du es auswählst."));
            open_question(title, body, "", tr("Got it", "Entendido", "Compris", "Verstanden"), NULL, 0);
            ask.icon = icon_of(s);
        } else if (s->ok) {
            ask_start(s, 1);
        } else
            explain(s);
        snprintf(ask.key, sizeof ask.key, "%s", s->key);
        calm = now() + .8;
    }
    keep_visible();
    dirty = 1;
}

static void read_scan(void) {
    ssize_t n;
    while ((n = read(scan_fd, scan_text + scan_size, sizeof scan_text - 1 - scan_size)) > 0) scan_size += n;
    if (n < 0 && (errno == EAGAIN || errno == EINTR)) return;
    scan_text[scan_size] = 0;
    close(scan_fd); scan_fd = -1;
    waitpid(scan_pid, NULL, 0);
    use_scan();
}

/* Called all the time. Starts the work that is waiting and tells how it ended. */
static void task_step(void) {
    int status;
    if (task_pid > 0 && waitpid(task_pid, &status, WNOHANG) == task_pid) {
        char path[300];
        int ok = WIFEXITED(status) && !WEXITSTATUS(status), ejected = !strcmp(task_next[0], "eject");
        task_pid = 0;
        *message = 0;
        snprintf(path, sizeof path, "%s/message", state_dir);
        read_line(path, message, sizeof message);
        unlink(path);
        /* Good news go away by themselves, problems stay. */
        message_until = ok ? now() + 15 : 0;
        if (ok && ejected) { /* take it off the list now, without waiting for the scan */
            int kept = 0, at = focus;
            for (int i = 0; i < count; i++) {
                if (strcmp(systems[i].disk, task_next[1])) { systems[kept++] = systems[i]; continue; }
                if (i < focus) at--;
            }
            if (focus < count && at >= kept) at = kept ? kept - 1 : 0;
            focus = at; count = kept; on_eject = 0;
            keep_visible();
            /* The list moved under the finger of the user. */
            calm = now() + .5;
        }
        **task_next = 0;
        scan_again = 1;
        dirty = 1;
    }
    if (**task_next && !task_pid && (scan_fd < 0 || now() > task_limit)) {
        task_pid = fork();
        if (task_pid == 0) {
            int null = open("/dev/null", O_RDWR);
            for (int i = 0; i < 3; i++) dup2(null, i);
            if (*task_next[2]) execl("/bin/sh", "sh", task_command, task_next[0], task_next[1], task_next[2], (char *)NULL);
            else execl("/bin/sh", "sh", task_command, task_next[0], task_next[1], (char *)NULL);
            _exit(127);
        }
        if (task_pid < 0) { task_pid = 0; **task_next = 0; *message = 0; dirty = 1; }
    }
    if (message_until && now() > message_until) {
        char path[300], light[32] = "";
        message_until = 0;
        *message = 0;
        dirty = 1;
        snprintf(path, sizeof path, "%s/light", state_dir);
        read_line(path, light, sizeof light);
        if (!strcmp(light, "unplug")) set_light("menu");
    }
}

/* Called all the time. The countdown waits until gamepads and keyboards work, and
 * gives up if the drive does not show up, or if two drives have the same UUID. */
static void auto_step(void) {
    char path[300];
    if (busy()) { auto_until += now() - auto_seen; auto_seen = now(); return; } /* the clock waits too */
    auto_seen = now();
    if (auto_left >= 0) {
        if (!ask.open || strcmp(ask.action, auto_action)) { auto_left = -1; auto_seconds = 0; set_light("idle"); return; }
        int left = auto_until - now() + .999;
        if (left <= 0) { finish(auto_action); return; }
        if (left != auto_left) { auto_left = left; auto_text(); dirty = 1; }
        return;
    }
    if (!auto_seconds || !scanned || ask.open || map_open || help_open) return;
    if (now() - auto_from > 60) { auto_seconds = 0; return; }
    snprintf(path, sizeof path, "%s/hardware-done", state_dir);
    if (access(path, F_OK)) return;
    int which = -1;
    const struct system *inner = *opened ? NULL : auto_inside();
    for (int i = 0; inner && i < count; i++) if (auto_match(&systems[i])) { auto_seconds = 0; return; }
    if (inner) show_drive(drive_of(inner));
    for (int i = 0; i < count; i++) if (auto_match(&systems[i])) {
        if (which >= 0) { auto_seconds = 0; return; }
        which = i;
    }
    if (which < 0) return;
    focus = which; on_eject = 0; keep_visible();
    snprintf(auto_action, sizeof auto_action, "cartridge %s", systems[which].dev);
    open_question(systems[which].name, "", auto_action, tr("Start now", "Iniciar ahora", "Démarrer", "Jetzt starten"),
                  tr("Stay in the menu", "Quedarme en el menú", "Rester dans le menu", "Im Menü bleiben"), 0);
    snprintf(ask.key, sizeof ask.key, "%s", systems[which].key);
    auto_left = auto_seconds; auto_until = now() + auto_seconds;
    auto_seconds = 0;
    auto_text();
    set_light("busy"); /* breathing: do not unplug */
    dirty = 1;
}

/* ---------- trying a screen mode ---------- */

/* The screen mode has just changed and may be black: go back to the old one unless
 * somebody says that it is fine. "No" is selected, as blind presses are likely. */
static double trial_until;
static int trial_left;
static void trial_step(void) {
    char body[400];
    if (!trial_until) return;
    int left = trial_until - now() + .999;
    if (!ask.open) {
        if (!trial_left) { /* the first time */
            open_question(tr("Do you see this well?", "¿Se ve bien?", "Tu vois bien cet écran ?", "Ist das Bild gut?"), "", "screen keep",
                          tr("Yes, keep it", "Sí, dejarla así", "Oui, garder", "Ja, behalten"),
                          tr("No, go back", "No, volver", "Non, revenir", "Nein, zurück"), 1);
        } else left = 0;
    }
    if (left <= 0) { finish("screen undo"); return; }
    if (left == trial_left) return;
    trial_left = left;
    snprintf(body, sizeof body, tr("Safe screen: 1920x1080 at 60 Hz. It also applies to the systems you start.\n \nIf you do not answer, it goes back in %d seconds.",
             "Pantalla segura: 1920x1080 a 60 Hz. También vale para los sistemas que inicies.\n \nSi no respondes, vuelve a como estaba en %d segundos.",
             "Écran sûr : 1920x1080 à 60 Hz. Il vaut aussi pour les systèmes que tu démarres.\n \nSans réponse, retour en arrière dans %d secondes.",
             "Sicherer Bildschirm: 1920x1080 bei 60 Hz, auch für die gestarteten Systeme.\n \nOhne Antwort geht es in %d Sekunden zurück."), left);
    snprintf(ask.body, sizeof ask.body, "%s", body);
    dirty = 1;
}

/* ---------- gamepad watch ---------- */

/* Runs while a system is open: turns off a wireless gamepad that nobody touches and
 * follows its headphone jack. No button of a gamepad closes the system. Only the state
 * of the buttons is read, so it does not disturb the games. */
#define MAX_PADS 8
static struct pad { int fd; char name[32]; int touch; struct rest rest; } watched[MAX_PADS];
static int watched_count;

static void find_pads(void) {
    DIR *d = opendir("/dev/input");
    struct dirent *e;
    while (d && (e = readdir(d)) && watched_count < MAX_PADS) {
        uint8_t keys[KEY_MAX / 8 + 1] = {0};
        char path[300];
        int old = 0;
        if (strncmp(e->d_name, "event", 5) || strlen(e->d_name) > 20) continue;
        for (int i = 0; i < watched_count; i++) old |= !strcmp(watched[i].name, e->d_name);
        if (old) continue;
        snprintf(path, sizeof path, "/dev/input/%s", e->d_name);
        int fd = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) continue;
        ioctl(fd, EVIOCGBIT(EV_KEY, sizeof keys), keys);
        int touch = BIT(keys, BTN_TOUCH) && !BIT(keys, BTN_SOUTH) && is_ps5_pad(fd); /* only to know if it is in use */
        if (!touch && (!BIT(keys, BTN_SOUTH) || !BIT(keys, BTN_THUMBL) || !BIT(keys, BTN_THUMBR))) { close(fd); continue; }
        struct pad *p = &watched[watched_count++];
        p->fd = fd; p->touch = touch;
        rest_begin(&p->rest, fd);
        snprintf(p->name, sizeof p->name, "%s", e->d_name);
    }
    if (d) closedir(d);
}

static void watch_pads(void) {
    double look = 0, jack = 0;
    for (;;) {
        double t = now();
        if (t - look > 2) { find_pads(); look = t; }
        if (t - jack > .5) { headphones(); jack = t; }
        for (int i = watched_count - 1; i >= 0; i--) {
            uint8_t keys[KEY_MAX / 8 + 1] = {0};
            if (ioctl(watched[i].fd, EVIOCGKEY(sizeof keys), keys) < 0) { /* unplugged */
                close(watched[i].fd);
                watched[i] = watched[--watched_count];
                continue;
            }
            struct input_event e[64];
            ssize_t size;
            while ((size = read(watched[i].fd, e, sizeof e)) > 0) /* a press shorter than a turn of the loop */
                for (int k = 0; k < (int)(size / sizeof *e); k++) if (e[k].type == EV_KEY) pad_used(watched[i].rest.address);
            rest_look(&watched[i].rest, watched[i].fd);
        }
        rest_step();
        usleep(100000);
    }
}

/* ---------- main ---------- */

static int run(const char *input) {
    char path[300];
    make_back();
    read_line("/sys/class/dmi/id/product_name", machine, sizeof machine);
    read_line("/proc/sys/kernel/osrelease", kernel, sizeof kernel);
    snprintf(path, sizeof path, "%s/message", state_dir);
    read_line(path, message, sizeof message);
    unlink(path);
    char zone[64] = "";
    snprintf(path, sizeof path, "%s/timezone", state_dir);
    read_line(path, zone, sizeof zone);
    place = find_zone(zone);
    if (input) {
        struct input in = { .fd = open(input, O_RDWR | O_NONBLOCK | O_CLOEXEC), .mouse = 1, .pad = 1, .effect = -1,
                            .max = { 255, 255 } }; /* as a DualSense */
        if (in.fd < 0) return 2;
        inputs[input_count++] = in;
        inputs[0].touchpad = test_touchpad;
    }
    auto_from = now();
    double last_second = 0, last_look = 0, last_move = now();
    while (!finished) {
        double t = now();
        for (int i = 0; i < input_count; i++) rest_look(&inputs[i].rest, inputs[i].fd);
        rest_step();
        if (!input && t - last_look > 1) {
            char ready[300];
            snprintf(ready, sizeof ready, "%s/bluetooth/ready", state_dir);
            int there = !access(ready, F_OK);
            if (there != wireless) { wireless = there; dirty = 1; }
            find_inputs(); last_look = t;
        }
        move_pointer(t - last_move); last_move = t;
        task_step();
        auto_step();
        trial_step();
        if (finished) break;
        watch_partitions();
        if (scan_again && scan_fd < 0 && t >= scan_after && !busy()) start_scan();
        if (t - last_second >= 1) { last_second = t; dirty = 1; own_step(); }
        if (dirty) { dirty = 0; render(); present(1); }
        else if (mouse_seen && (!drawn || mouse_x != drawn_x || mouse_y != drawn_y)) present(0);

        struct pollfd p[MAX_INPUTS + 1];
        int n = input_count;
        for (int i = 0; i < n; i++) p[i] = (struct pollfd){ .fd = inputs[i].fd, .events = POLLIN };
        p[n] = (struct pollfd){ .fd = scan_fd, .events = POLLIN };
        if (poll(p, n + 1, tilted() ? 12 : 200) <= 0) continue;
        if (scan_fd >= 0 && p[n].revents) read_scan();
        for (int i = n - 1; i >= 0 && !finished; i--) {
            struct input_event e[64];
            ssize_t size;
            if (!p[i].revents) continue;
            while (!finished && (size = read(inputs[i].fd, e, sizeof e)) > 0)
                for (int k = 0; k < (int)(size / sizeof *e) && !finished; k++) handle(&inputs[i], &e[k]);
            if (size == 0 || (size < 0 && errno != EAGAIN && errno != EINTR) || (p[i].revents & (POLLERR | POLLHUP))) {
                close(inputs[i].fd); /* unplugged */
                ps5_pads -= inputs[i].ps5; pads -= inputs[i].pad;
                keyboards -= inputs[i].keyboard;
                dirty = 1;
                inputs[i] = inputs[--input_count];
            }
        }
    }
    return 0;
}

/* A guest that was stopped by force may leave the console in graphics mode or
 * with its keyboard off: put it back as a text console. */
static int reset_console(void) {
    struct vt_mode automatic = { .mode = VT_AUTO };
    int fd = open("/dev/tty", O_RDWR | O_CLOEXEC);
    if (fd < 0) return 1;
    ioctl(fd, VT_SETMODE, &automatic);
    ioctl(fd, KDSKBMODE, K_UNICODE);
    return ioctl(fd, KDSETMODE, KD_TEXT) != 0;
}

/* Closes every swap area in use (see lib/keep). Their names are in /proc/swaps. */
static int close_swaps(void) {
    char lines[16][512]; int n = 0, bad = 0;
    FILE *f = fopen("/proc/swaps", "r");
    if (!f) return 0;
    while (n < 16 && fgets(lines[n], sizeof lines[n], f))
        if (lines[n][0] == '/' && strchr(lines[n], ' ')) { *strchr(lines[n], ' ') = 0; n++; }
    fclose(f);
    while (n--) {
        char dev[600]; /* a closed system took its /dev away: then /dev/zram0 is listed as /zram0 */
        snprintf(dev, sizeof dev, "/dev%s", lines[n]);
        if (swapoff(lines[n]) && swapoff(dev)) bad = 1;
    }
    return bad;
}

/* Succeeds if nobody holds a drive: the kernel refuses O_EXCL on mounted ones. */
static int is_free(const char *device) {
    int fd = open(device, O_RDONLY | O_EXCL | O_CLOEXEC);
    return fd < 0;
}

/* ---------- drives behind USB adapters, through their sg device ---------- */

/* Sends a command that writes nothing. Returns 0 if it went well, or -1; with an
 * answer of the drive, why[0] is the sense key and why[1] its additional code. */
static int ask_drive(int fd, const unsigned char *command, int size, unsigned char *to, int length, int *why) {
    unsigned char sense[32] = {0}, copy[16];
    memcpy(copy, command, size);
    sg_io_hdr_t h = { .interface_id = 'S', .cmdp = copy, .cmd_len = size, .dxferp = to, .dxfer_len = length,
                      .dxfer_direction = length ? SG_DXFER_FROM_DEV : SG_DXFER_NONE,
                      .sbp = sense, .mx_sb_len = sizeof sense, .timeout = 20000 };
    why[0] = why[1] = 0;
    if (ioctl(fd, SG_IO, &h)) return -1;
    if (h.sb_len_wr > 2) {
        int old = (sense[0] & 0x7e) == 0x70; /* the fixed format */
        why[0] = sense[old ? 2 : 1] & 15; why[1] = sense[old ? 12 : 2];
    }
    return h.status || h.host_status ? -1 : 0;
}

/* Prints what is inside an adapter: "absent", "serial NUMBER" or just "ready". Does
 * not wake up a stopped drive. */
static int drive_state(const char *device) {
    static const unsigned char ready[6] = {0}, identify[16] = { 0x85, 4 << 1, 0x0e, 0, 0, 0, 1, [14] = 0xec };
    unsigned char id[512] = {0};
    char serial[21] = "";
    int why[2], n = 0, fd = open(device, O_RDWR | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return 1;
    /* Unit attention (6): only news about the past. Ask again. */
    for (int i = 0; i < 4 && ask_drive(fd, ready, sizeof ready, NULL, 0, why) && why[0] == 6; i++);
    if (why[1] == 0x3a) { puts("absent"); return 0; } /* medium not present */
    if (!ask_drive(fd, identify, sizeof identify, id, sizeof id, why))
        for (int i = 20; i < 40; i++) { /* ATA swaps the letters in pairs */
            unsigned char c = id[i ^ 1];
            if ((c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '-') serial[n++] = c;
        }
    if (n) printf("serial %s\n", serial); else puts("ready");
    return 0;
}

static int drive_stop(const char *device) {
    static const unsigned char stop[6] = { 0x1b };
    int why[2], fd = open(device, O_RDWR | O_NONBLOCK | O_CLOEXEC);
    return fd < 0 || ask_drive(fd, stop, sizeof stop, NULL, 0, why);
}

/* Prints the CPU of a program file, to tell a PC drive from an ARM one. */
static int print_machine(const char *file) {
    unsigned char h[20] = {0};
    int fd = open(file, O_RDONLY | O_CLOEXEC);
    if (fd < 0 || read(fd, h, sizeof h) != sizeof h || memcmp(h, "\177ELF", 4)) return 1;
    int m = h[18] | h[19] << 8;
    if (m == 62) puts("x86-64");
    else if (m == 3) puts("x86");
    else if (m == 183 || m == 40) puts("ARM");
    else printf("%d\n", m);
    return 0;
}

/* Prints the address of the adapter hciINDEX. Without BlueZ headers: the kernel ABI is fixed. */
static int bluetooth_address(int index) {
    struct { uint16_t id; char name[8]; uint8_t address[6]; uint8_t rest[256]; } info = { .id = index };
    int s = socket(31 /* AF_BLUETOOTH */, SOCK_RAW | SOCK_CLOEXEC, 1 /* BTPROTO_HCI */), any = 0;
    if (s < 0 || ioctl(s, _IOR('H', 211, int), &info)) return 1; /* HCIGETDEVINFO */
    for (int i = 0; i < 6; i++) any |= info.address[i];
    if (!any) return 1;
    for (int i = 5; i >= 0; i--) printf("%02X%s", info.address[i], i ? ":" : "\n");
    return 0;
}

int main(int argc, char **argv) {
    read_pad_sleep();
    const char *screen = "/dev/fb0", *size = NULL, *input = NULL;
    int stock = 0;
    for (int i = 1; i < argc; i++) {
        const char *v = i + 1 < argc ? argv[i + 1] : "";
        if (!strcmp(argv[i], "--stock")) { stock = 1; continue; }
        if (!strcmp(argv[i], "--reset-console")) return reset_console();
        /* The poweroff and reboot tools differ between initramfs images. */
        if (!strcmp(argv[i], "--swapoff")) return close_swaps();
        if (!strcmp(argv[i], "--poweroff")) return reboot(RB_POWER_OFF) != 0;
        if (!strcmp(argv[i], "--reboot")) return reboot(RB_AUTOBOOT) != 0;
        i++;
        if (!strcmp(argv[i - 1], "--machine")) return print_machine(v);
        if (!strcmp(argv[i - 1], "--free")) return is_free(v);
        if (!strcmp(argv[i - 1], "--bluetooth-address")) return bluetooth_address(atoi(v));
        if (!strcmp(argv[i - 1], "--drive-state")) return drive_state(v);
        if (!strcmp(argv[i - 1], "--drive-stop")) return drive_stop(v);
        if (!strcmp(argv[i - 1], "--pad-sleep")) { pad_sleep = atoi(v); continue; } /* seconds, for tests */
        if (!strcmp(argv[i - 1], "--watch-pads")) watch_pads();
        if (!strcmp(argv[i - 1], "--language")) {
            for (int k = 0; k < LANGUAGES; k++) if (!strcmp(v, codes[k])) language = k;
        } else if (!strcmp(argv[i - 1], "--state")) state_dir = v;
        else if (!strcmp(argv[i - 1], "--autostart")) auto_seconds = atoi(v);
        else if (!strcmp(argv[i - 1], "--autostart-uuid")) auto_uuid = v;
        else if (!strcmp(argv[i - 1], "--trial")) trial_until = now() + atoi(v);
        /* The rest is for tests. */
        else if (!strcmp(argv[i - 1], "--fb")) screen = v;
        else if (!strcmp(argv[i - 1], "--size")) size = v;
        else if (!strcmp(argv[i - 1], "--input")) { input = v; keyboards++; }
        else if (!strcmp(argv[i - 1], "--keyboards")) keyboards = atoi(v);
        else if (!strcmp(argv[i - 1], "--ps5-pads")) ps5_pads = pads = atoi(v);
        else if (!strcmp(argv[i - 1], "--touchpad")) test_touchpad = atoi(v);
        else if (!strcmp(argv[i - 1], "--power-dir")) power_dir = v;
        else if (!strcmp(argv[i - 1], "--wireless")) wireless = atoi(v);
        else if (!strcmp(argv[i - 1], "--scan")) scan_command = v;
        else if (!strcmp(argv[i - 1], "--task")) task_command = v;
        else if (!strcmp(argv[i - 1], "--help-dir")) help_dir = v;
        else if (!strcmp(argv[i - 1], "--partitions")) partitions_file = v;
        else { fprintf(stderr, "hvui: unknown option %s\n", argv[i - 1]); return 2; }
    }
    buttons[button_count++] = (struct button){ "detect", &I_FIND,
        { "Detect USB", "Detectar USB", "Détecter USB", "USB suchen" },
        { "Looks for a drive that you plugged in and is not on the list", "Busca un disco que conectaste y no sale en la lista",
          "Cherche un disque branché qui n'est pas dans la liste", "Sucht ein angeschlossenes Laufwerk, das nicht in der Liste steht" } };
    if (stock) buttons[button_count++] = (struct button){ "stock", &I_BOOT,
        { "Normal", "Normal", "Normal", "Normal" },
        { "Boots the main drive as always, without HyperVenom", "Arranca el disco principal como siempre, sin HyperVenom",
          "Démarre le disque principal comme d'habitude, sans HyperVenom", "Startet das Hauptlaufwerk wie immer, ohne HyperVenom" } };
    buttons[button_count++] = (struct button){ "shell", &I_TERMINAL,
        { "Terminal", "Terminal", "Terminal", "Terminal" },
        { "Command line, for advanced users", "Línea de comandos, para usuarios avanzados",
          "Ligne de commande, pour utilisateurs avancés", "Befehlszeile für erfahrene Benutzer" } };
    small_screen = safe_screen();
    if (small_screen) buttons[button_count++] = (struct button){ "screen", &I_SCREEN,
        { "Undo 1080p", "Quitar 1080p", "Sans 1080p", "1080p aus" },
        { "The screen goes back to the mode it had before", "La pantalla vuelve al modo que tenía antes",
          "L'écran revient au mode d'avant", "Der Bildschirm kehrt zum vorherigen Modus zurück" } };
    else buttons[button_count++] = (struct button){ "screen", &I_SCREEN,
        { "Safe 1080p", "1080p segura", "1080p sûr", "Sicher 1080p" },
        { "Does a system stay black? Choose this first, then start it", "¿Un sistema se queda en negro? Elige esto y luego inícialo",
          "Un système reste noir ? Choisis ceci, puis démarre-le", "Bleibt ein System schwarz? Wähle dies und starte es dann" } };
    buttons[button_count++] = (struct button){ "reboot", &I_AGAIN,
        { "Restart", "Reiniciar", "Redémarrer", "Neu starten" },
        { "Restarts the PS5 and goes back to its own system", "Reinicia la PS5 y vuelve a su propio sistema",
          "Redémarre la PS5 et revient à son propre système", "Startet die PS5 neu und kehrt zu ihrem System zurück" } };
    buttons[button_count++] = (struct button){ "poweroff", &I_POWER,
        { "Power off", "Apagar", "Éteindre", "Ausschalten" },
        { "Turns the PS5 off", "Apaga la PS5", "Éteint la PS5", "Schaltet die PS5 aus" } };

    buttons[button_count++] = (struct button){ "help", &I_HELP,
        { "Help", "Ayuda", "Aide", "Hilfe" },
        { "Explains how everything works", "Explica cómo funciona todo", "Explique comment tout fonctionne", "Erklärt, wie alles funktioniert" } };
    main_count = button_count; memcpy(main_buttons, buttons, sizeof buttons);

    if (open_screen(screen, size)) { fprintf(stderr, "hvui: no usable screen\n"); return 2; }
    if (!size) {
        tty = open("/dev/tty", O_RDWR | O_CLOEXEC);
        if (tty < 0) { fprintf(stderr, "hvui: no terminal\n"); return 2; }
    }
    /* The child draws; the parent only gives the text console back, even if the
     * child crashes. */
    pid_t child = fork();
    if (child == 0) {
        prctl(PR_SET_PDEATHSIG, SIGKILL);
        if (tty >= 0) ioctl(tty, KDSETMODE, KD_GRAPHICS);
        _exit(run(input));
    }
    int status = 0;
    signal(SIGINT, SIG_IGN); signal(SIGQUIT, SIG_IGN); signal(SIGHUP, SIG_IGN); signal(SIGTERM, SIG_IGN);
    if (child < 0) return 2;
    while (waitpid(child, &status, 0) < 0 && errno == EINTR);
    if (tty >= 0) ioctl(tty, KDSETMODE, KD_TEXT);
    return WIFEXITED(status) ? WEXITSTATUS(status) : 3;
}
