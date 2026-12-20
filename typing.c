#include <ctype.h>
#include <limits.h>
#include <errno.h>
#include <sys/file.h>
#include <dirent.h>
#include <fcntl.h>
#include <glob.h>
#include <linux/input.h>
#include <math.h>
#include <signal.h>
#include <pipewire/pipewire.h>
#include <sndfile.h>
#include <stdio.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <spa/param/audio/format-utils.h>
#include <spa/utils/ringbuffer.h>
#include <sys/ioctl.h>
#include <unistd.h>

struct clip { float data[16385]; int start, end; };
struct kbd { int fd, misses; struct spa_source *source; char path[PATH_MAX]; struct pack *pack; };
struct ctl { int expect, fd; struct spa_source *source; dev_t dev; ino_t ino; };
struct voice { struct clip *clip; double pos, step; float gain; };
struct bag { unsigned remaining; int last; };
struct pack {
    const char *name;
    int count, keyed, balatro, dialer;
    float gain;
    struct clip *clips;
    struct bag bag;
};
static struct pack *packs, *bindings[KEY_MAX+1];
static int count, total;
static struct pw_loop *loop_;
static struct kbd kbds[16];
static struct ctl stdin_ctl, fifo_ctl;
static const char *restrictpath;
static struct spa_source *rescan_timer;
static const char *ctlpath;
static struct spa_source *mousesource;
static _Atomic int pitchpct = 100;
static int nkbds, tracing;
static struct bag modes = {0,-1};

enum { layers = 4, chord = 16, capacity = 64 };
struct stroke { int key, down; struct pack *pack; int64_t stamp, seen; };
static struct spa_ringbuffer pending;
static struct stroke strokes[capacity];

static unsigned roll(void);

static int draw(struct bag *bag, int size) {
    if (size < 2) return 0;
    if (size >= 32) {
        int i;
        do i = roll()%size; while (i == bag->last);
        return bag->last = i;
    }
    if (size == 1) return 0;
    if (!bag->remaining) bag->remaining = (1u << size)-1;
    int i;
    do i = roll()%size; while (i == bag->last || !(bag->remaining & (1u << i)));
    bag->remaining &= ~(1u << i);
    bag->last = i;
    return i;
}

static struct voice current[chord*layers], tail[chord*layers], up[chord];
static int voices, tails, lifts;
static float weights[layers];
static int mixed, lockfd;
static struct pack *release, *mousepack;
static unsigned char letters[KEY_MAX+1];
static struct voice click;
static _Atomic int pendingclick = -1;
static char statday[16];
static unsigned long dayhits;
static _Atomic int focus, quiet, volume = 100;
static unsigned long hits;
static int dirty;
static const char *statfile;
static FILE *bench;
static int benchmark, benchmarked;
static void input(void *data, int fd, uint32_t mask);
static void app(void *data, int fd, uint32_t mask);
static void drop(struct kbd *k);
static void openctl(void);

static int persist(const char *suffix, const char *date, unsigned long value) {
    char path[PATH_MAX], tmp[PATH_MAX+5];
    if (snprintf(path,sizeof path,"%s%s",statfile,suffix) >= (int)sizeof path) return -1;
    snprintf(tmp,sizeof tmp,"%s.new",path);
    FILE *file = fopen(tmp,"w");
    if (!file) return -1;
    int written = fprintf(file,"%s%s%lu\n",date,*date ? " " : "",value);
    if (fclose(file) || written < 0 || rename(tmp,path)) {
        unlink(tmp);
        return -1;
    }
    return 0;
}

static void flush(void) {
    if (!dirty) return;
    if (!persist("","",hits) && !persist(".day",statday,dayhits)) dirty = 0;
}

static void tally(void) {
    static time_t last;
    time_t now = time(NULL);
    int changed = 0;
    if (last != now) {
        char today[16];
        struct tm stamp;
        localtime_r(&now,&stamp);
        strftime(today,sizeof today,"%Y-%m-%d",&stamp);
        if (statday[0] && strcmp(statday,today)) {
            char path[PATH_MAX];
            snprintf(path,sizeof path,"%s.days",statfile);
            FILE *days = fopen(path,"a");
            if (days) { fprintf(days,"%s %lu\n",statday,dayhits); fclose(days); }
            dayhits = 0;
            changed = 1;
        }
        snprintf(statday,sizeof statday,"%s",today);
        last = now;
    }
    hits++;
    dayhits++;
    dirty = 1;
    if (changed || hits % 16 == 0) flush();
}

static void parsemap(const char *spec) {
    while (spec && *spec) {
        int code = atoi(spec);
        const char *eq = strchr(spec,'=');
        if (code > 0 && code <= KEY_MAX && eq && eq[1] >= 'a' && eq[1] <= 'z')
            letters[code] = (unsigned char)eq[1];
        spec = strchr(spec,',');
        if (spec) spec++;
    }
}
static struct pw_stream *stream;
static struct pw_main_loop *loop;
static const char keys[KEY_MAX+1] = {
    [KEY_Q]='q',[KEY_W]='w',[KEY_E]='e',[KEY_R]='r',[KEY_T]='t',
    [KEY_Y]='y',[KEY_U]='u',[KEY_I]='i',[KEY_O]='o',[KEY_P]='p',
    [KEY_A]='a',[KEY_S]='s',[KEY_D]='d',[KEY_F]='f',[KEY_G]='g',
    [KEY_H]='h',[KEY_J]='j',[KEY_K]='k',[KEY_L]='l',[KEY_Z]='z',
    [KEY_X]='x',[KEY_C]='c',[KEY_V]='v',[KEY_B]='b',[KEY_N]='n',[KEY_M]='m'
};

static int quieter(const void *a, const void *b) {
    float x = *(const float *)a, y = *(const float *)b;
    return (x > y) - (x < y);
}

static void level(struct pack *pack) {
    float loud[256], peak = 0;
    int n = 0;
    for (int i=0; i<pack->count; i++) {
        struct clip *c = &pack->clips[i];
        int len = c->end - c->start;
        if (len < 1) continue;
        double power = 0;
        for (int j=c->start; j<c->end; j++) {
            float s = c->data[j];
            power += (double)s*s;
            if (fabsf(s) > peak) peak = fabsf(s);
        }
        loud[n++] = (float)sqrt(power/len);
    }
    if (!n || peak < 1e-4f) return;
    qsort(loud,n,sizeof loud[0],quieter);
    float middle = loud[n/2];
    if (middle < 1e-4f) return;
    float adjust = fminf(fmaxf(.063f/middle,.25f),4.f);
    if (peak*adjust > .92f) adjust = .92f/peak;
    pack->gain *= adjust;
    if (tracing) fprintf(stderr,"level %s %.3f %.2f\n",pack->name,pack->gain,adjust);
}

static int load(struct pack *pack) {
    pack->dialer = !strcmp(pack->name,"dialer") && pack->count == 12;
    pack->balatro = !strcmp(pack->name,"balatro") && pack->count > 1;
    pack->clips = calloc(pack->count,sizeof(struct clip));
    if (!pack->clips) return -1;
    for (int i=0; i<pack->count; i++) {
        char path[128];
        if (strcmp(pack->name,"animalese")) snprintf(path,sizeof path,"%s/%d.wav",pack->name,i);
        else snprintf(path,sizeof path,"animalese/%c.wav",'a'+i);
        struct stat st;
        int fd = open(path, O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC);
        if (fd < 0 && i < 26) {
            snprintf(path,sizeof path,"%s/%c.wav",pack->name,'a'+i);
            fd = open(path, O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC);
        }
        if (fd < 0 || fstat(fd,&st) || !S_ISREG(st.st_mode)) {
            if (fd >= 0) close(fd);
            return -1;
        }
        SF_INFO info = {0};
        SNDFILE *file = sf_open_fd(fd, SFM_READ, &info, 0);
        if (!file || info.channels != 1 || info.samplerate != 22050) {
            if (file) sf_close(file);
            close(fd);
            return -1;
        }
        struct clip *c = &pack->clips[i];
        c->end = sf_read_float(file, c->data, 16384);
        sf_close(file);
        close(fd);
        while (c->start < c->end && fabsf(c->data[c->start]) < .008f) c->start++;
        if (c->start == c->end) return -1;
        c->start = SPA_MAX(0, c->start-8);
    }
    level(pack);
    return 0;
}

static int64_t micros(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec*1000000 + t.tv_nsec/1000;
}

static unsigned seed;

static unsigned roll(void) {
    seed ^= seed << 13;
    seed ^= seed >> 17;
    seed ^= seed << 5;
    return seed;
}

static void devkey(int fd, char *out, size_t size) {
    struct input_id id;
    char uniq[64] = "";
    if (ioctl(fd,EVIOCGID,&id)) { snprintf(out,size,"0000:0000"); return; }
    if (ioctl(fd,EVIOCGUNIQ(sizeof uniq),uniq)) uniq[0] = 0;
    uniq[sizeof uniq-1] = 0;
    for (char *p = uniq; *p; p++) *p = (char)tolower((unsigned char)*p);
    if (uniq[0]) snprintf(out,size,"%04x:%04x:%s",id.vendor,id.product,uniq);
    else snprintf(out,size,"%04x:%04x",id.vendor,id.product);
}

static struct pack *mapped(const char *key) {
    const char *spec = getenv("YAP_DEVICEPACK");
    while (spec && *spec) {
        const char *comma = strchr(spec,',');
        const char *eq = strchr(spec,'=');
        if (eq && (!comma || eq < comma)) {
            size_t len = (size_t)(eq-spec);
            int index = atoi(eq+1);
            if (strlen(key) == len && !strncmp(key,spec,len) && index > 0 && index <= total)
                return &packs[index-1];
        }
        spec = comma ? comma+1 : NULL;
    }
    return NULL;
}

static int watch(struct kbd *k) {
    k->source = pw_loop_add_io(loop_,k->fd,SPA_IO_IN,false,input,k);
    return k->source ? 0 : -1;
}

static int iskbd(int fd) {
    unsigned char bits[KEY_MAX/8+1];
    memset(bits,0,sizeof bits);
    if (ioctl(fd,EVIOCGBIT(EV_KEY,sizeof bits),bits) < 0) return 0;
    int wanted[] = {KEY_A, KEY_B, KEY_SPACE, KEY_ENTER};
    for (size_t i=0; i<sizeof wanted/sizeof wanted[0]; i++) {
        int code = wanted[i];
        if (!(bits[code/8] & (1 << (code%8)))) return 0;
    }
    return 1;
}

static int adddevice(const char *path) {
    char real[PATH_MAX];
    if (!realpath(path,real)) return -1;
    int slot = nkbds;
    for (int i=0; i<nkbds; i++) {
        if (kbds[i].fd >= 0) {
            if (!strcmp(kbds[i].path,real)) return 0;
        } else if (slot == nkbds) slot = i;
    }
    if (slot >= (int)(sizeof kbds/sizeof kbds[0])) return -1;
    int fd = open(real,O_RDONLY|O_NONBLOCK|O_CLOEXEC);
    if (fd < 0) return -1;
    if (!iskbd(fd)) { close(fd); return -1; }
    int clockId = CLOCK_MONOTONIC;
    if (ioctl(fd,EVIOCSCLOCKID,&clockId)) perror("clock");
    struct kbd *k = &kbds[slot];
    k->fd = fd;
    k->misses = 0;
    snprintf(k->path,sizeof k->path,"%s",real);
    char key[80];
    devkey(fd,key,sizeof key);
    k->pack = mapped(key);
    if (slot == nkbds) nkbds++;
    if (watch(k)) { close(fd); k->fd = -1; return -1; }
    return 0;
}

static void drop(struct kbd *k) {
    if (k->source) { pw_loop_destroy_source(loop_,k->source); k->source = NULL; }
    if (k->fd >= 0) { close(k->fd); k->fd = -1; }
}

static void mouse(void);

static void scan(void) {
    mouse();
    if (restrictpath) { adddevice(restrictpath); return; }
    DIR *dir = opendir("/dev/input");
    if (!dir) return;
    struct dirent *entry;
    char path[512];
    while ((entry = readdir(dir))) {
        if (strncmp(entry->d_name,"event",5)) continue;
        snprintf(path,sizeof path,"/dev/input/%s",entry->d_name);
        adddevice(path);
    }
    closedir(dir);
}

static void rescan(void *data, uint64_t ticks) {
    (void)data;
    (void)ticks;
    flush();
    scan();
    int dead = !nkbds || (mousepack && !mousesource);
    for (int i=0; i<nkbds; i++)
        if (kbds[i].fd < 0 && kbds[i].misses < 40) { kbds[i].misses++; dead = 1; }
    openctl();
    if (rescan_timer) {
        struct timespec wait = {.tv_sec = dead ? 3 : 5, .tv_nsec = 0};
        pw_loop_update_timer(loop_,rescan_timer,&wait,&wait,false);
    }
}

static void unhook(void) {
    if (!mousesource) return;
    pw_loop_destroy_source(loop_,mousesource);
    mousesource = NULL;
    atomic_store(&pendingclick,-1);
}

static void mousedev(void *data, int fd, uint32_t mask) {
    (void)data;
    if (mask & (SPA_IO_ERR | SPA_IO_HUP)) { unhook(); return; }
    struct input_event events[64];
    ssize_t n = read(fd, events, sizeof events);
    if (n < 0 && (errno == EAGAIN || errno == EINTR)) return;
    if (n <= 0) { unhook(); return; }
    int slot = -1;
    for (size_t i=0; i<(size_t)n/sizeof events[0]; i++) {
        struct input_event e = events[i];
        if (e.type == EV_KEY && e.value == 1) {
            if (e.code == BTN_LEFT) slot = 0;
            else if (e.code == BTN_RIGHT) slot = 1;
            else if (e.code == BTN_MIDDLE) slot = 2;
        } else if (e.type == EV_REL && e.code == REL_WHEEL && e.value) {
            slot = e.value > 0 ? 3 : 4;
        }
    }
    if (slot >= 0) atomic_store(&pendingclick,slot);
}

static void attach(const char *path) {
    int fd = open(path,O_RDONLY|O_NONBLOCK|O_CLOEXEC);
    if (fd < 0) return;
    unsigned char bits[KEY_MAX/8+1] = {0};
    if (ioctl(fd,EVIOCGBIT(EV_KEY,sizeof bits),bits) >= 0 &&
        (bits[BTN_LEFT/8] & (1 << (BTN_LEFT%8))))
        mousesource = pw_loop_add_io(loop_,fd,SPA_IO_IN,true,mousedev,NULL);
    if (!mousesource) close(fd);
}

static void mouse(void) {
    if (!mousepack || mousesource) return;
    const char *path = getenv("YAP_MOUSE");
    if (!path || !*path) return;
    if (strcmp(path,"auto")) { attach(path); return; }
    const char *patterns[] = {"/dev/input/by-path/*-event-mouse","/dev/input/by-id/*-event-mouse"};
    for (size_t i=0; i<sizeof patterns/sizeof *patterns && !mousesource; i++) {
        glob_t paths = {0};
        if (!glob(patterns[i],0,NULL,&paths))
            for (size_t j=0; j<paths.gl_pathc && !mousesource; j++) attach(paths.gl_pathv[j]);
        globfree(&paths);
    }
}

static void submit(int key, int down, struct pack *pack, int64_t stamp) {
    uint32_t index;
    if (spa_ringbuffer_get_write_index(&pending,&index) >= capacity) return;
    strokes[index%capacity] = (struct stroke){key,down,pack,stamp,benchmark ? micros() : 0};
    spa_ringbuffer_write_update(&pending,index+1);
}

static void input(void *data, int fd, uint32_t mask) {
    struct kbd *k = data;
    if (mask & (SPA_IO_ERR | SPA_IO_HUP)) { drop(k); return; }
    struct input_event events[64];
    ssize_t n = read(fd, events, sizeof events);
    if (n < 0 && (errno == EAGAIN || errno == EINTR)) return;
    if (n <= 0) { drop(k); return; }
    if (flock(lockfd,LOCK_SH|LOCK_NB)) return;
    flock(lockfd,LOCK_UN);
    for (size_t i=0; i<(size_t)n/sizeof events[0]; i++) {
        struct input_event e = events[i];
        if (e.type != EV_KEY || (e.value != 1 && !(release && e.value == 0)) || e.code > KEY_MAX) continue;
        if (letters[e.code] || keys[e.code] || bindings[e.code] || (e.code >= KEY_1 && e.code <= KEY_BACKSPACE) ||
            e.code == KEY_SPACE || e.code == KEY_ENTER ||
            e.code == KEY_COMMA || e.code == KEY_DOT || e.code == KEY_SLASH ||
            e.code == KEY_LEFTBRACE || e.code == KEY_RIGHTBRACE ||
            (e.code >= KEY_SEMICOLON && e.code <= KEY_GRAVE) || e.code == KEY_BACKSLASH) {
            submit(e.code,e.value,k->pack,(int64_t)e.time.tv_sec*1000000+e.time.tv_usec);
            if (statfile && e.value == 1) tally();
        }
    }
}

static float sample(struct voice *v) {
    int i = v->pos;
    if (!v->clip || i < 0 || i >= v->clip->end) return 0;
    float *p = v->clip->data+i;
    float x = p[0]+(p[1]-p[0])*(v->pos-i);
    v->pos += v->step;
    return x*v->gain;
}

static struct voice play(struct pack *pack, int key, float gain) {
    int pending = letters[key] ? letters[key]-'a' : keys[key] ? keys[key]-'a' : (int)(roll()%26);
    if (pack->balatro) pending = roll()%5 ? 0 : 1+draw(&pack->bag,pack->count-1);
    else if (pack->dialer && key >= KEY_1 && key <= KEY_0)
        pending = key == KEY_0 ? 10 : key-KEY_1;
    else if (!pack->keyed) pending = draw(&pack->bag,pack->count);
    else if (pack->count == 29) {
        if (key == KEY_SPACE) pending = 26;
        if (key == KEY_ENTER) pending = 27;
        if (key == KEY_BACKSPACE) pending = 28;
    }
    struct clip *c = &pack->clips[pending];
    double speed = pack->dialer ? 1.0 : exp2((roll()/(double)UINT32_MAX-.5)*.1);
    return (struct voice){c,c->start,speed*atomic_load(&pitchpct)*.01*22050/48000,pack->gain*gain};
}

static void app(void *data, int fd, uint32_t mask) {
    struct ctl *c = data;
    if (mask & (SPA_IO_ERR | SPA_IO_HUP)) {
        pw_loop_destroy_source(loop_,c->source);
        c->source = NULL;
        c->fd = -1;
        return;
    }
    unsigned char bytes[16];
    ssize_t n = read(fd,bytes,sizeof bytes);
    if (n < 0 && (errno == EAGAIN || errno == EINTR)) return;
    if (n <= 0) {
        pw_loop_destroy_source(loop_,c->source);
        c->source = NULL;
        c->fd = -1;
        return;
    }
    for (ssize_t i=0; i<n; i++) {
        unsigned char id = bytes[i];
        if (c->expect == 252 && id <= 100) {
            atomic_store(&volume,id);
            if (tracing) fprintf(stderr,"volume %d\n",id);
            c->expect = 0;
            continue;
        }
        if (c->expect == 251 && id >= 50 && id <= 200) {
            atomic_store(&pitchpct,id);
            c->expect = 0;
            continue;
        }
        c->expect = 0;
        if (id == 252 || id == 251) { c->expect = id; continue; }
        if (id == 254) { atomic_store(&quiet,1); continue; }
        if (id == 253) { atomic_store(&quiet,0); continue; }
        if (id <= total) atomic_store(&focus,id);
    }
}

static void openctl(void) {
    if (!ctlpath || !*ctlpath) return;
    struct stat st;
    if (fifo_ctl.source) {
        if (!stat(ctlpath,&st) && st.st_dev == fifo_ctl.dev && st.st_ino == fifo_ctl.ino) return;
        pw_loop_destroy_source(loop_,fifo_ctl.source);
        fifo_ctl.source = NULL;
        fifo_ctl.fd = -1;
    }
    if (fifo_ctl.fd >= 0) { close(fifo_ctl.fd); fifo_ctl.fd = -1; }
    int fd = open(ctlpath,O_RDWR|O_NONBLOCK|O_CLOEXEC);
    if (fd < 0) return;
    if (fstat(fd,&st) || !S_ISFIFO(st.st_mode)) { close(fd); return; }
    fifo_ctl.fd = fd;
    fifo_ctl.dev = st.st_dev;
    fifo_ctl.ino = st.st_ino;
    fifo_ctl.source = pw_loop_add_io(loop_,fd,SPA_IO_IN,true,app,&fifo_ctl);
    if (!fifo_ctl.source) { close(fd); fifo_ctl.fd = -1; }
}

static void render(void *data) {
    (void)data;
    struct pw_buffer *b = pw_stream_dequeue_buffer(stream);
    if (!b) return;
    struct spa_data *d = b->buffer->datas;
    float *out = d->data;
    uint32_t frames = d->maxsize/sizeof(float);
    if (b->requested && b->requested < frames) frames = b->requested;
    static int64_t pressed;
    uint32_t start;
    int n = spa_ringbuffer_get_read_index(&pending,&start);
    int64_t now = micros();
    if (now-pressed > 700000) voices = tails = 0;
    int downs = 0, releases = 0;
    for (int i=0; i<n; i++) {
        struct stroke *slot = &strokes[(start+i)%capacity];
        struct stroke e = *slot;
        *slot = (struct stroke){0};
        if (i<n-chord || now-e.stamp >= 30000) continue;
        if (!e.down) {
            if (!releases++) lifts = 0;
            if (release) up[lifts++] = play(release,e.key,.45f);
            continue;
        }
        if (benchmark) fprintf(bench,"%lld %lld %lld\n",(long long)e.stamp,(long long)e.seen,(long long)now);
        if (!downs++) {
            memcpy(tail,current,voices*sizeof *current);
            tails = voices;
            voices = 0;
        }
        pressed = e.stamp;
        int id = atomic_load(&focus);
        struct pack *pack = e.pack ? e.pack : bindings[e.key];
        if (!pack && id) pack = &packs[id-1];
        if (!pack && !mixed) pack = &packs[draw(&modes,count)];
        if (tracing) fprintf(stderr,"play %s %d\n",pack ? pack->name : "mix",e.key);
        if (pack) current[voices++] = play(pack,e.key,1);
        else for (int j=0; j<count; j++) current[voices++] = play(&packs[j],e.key,weights[j]);
    }
    if (n) spa_ringbuffer_read_update(&pending,start+n);
    int slot = atomic_exchange(&pendingclick,-1);
    if (slot >= 0 && mousepack && slot < mousepack->count) {
        struct clip *c = &mousepack->clips[slot];
        click = (struct voice){c,c->start,atomic_load(&pitchpct)*.01*22050/48000,mousepack->gain};
    }
    float gain = atomic_load(&quiet) ? 0.f : atomic_load(&volume)*.01f;
    for (uint32_t i=0; i<frames; i++) {
        float value = sample(&click);
        for (int j=0; j<lifts; j++) value += sample(&up[j]);
        for (int j=0; j<voices; j++) value += sample(&current[j]);
        for (int j=0; j<tails; j++) {
            value += sample(&tail[j]);
            tail[j].gain *= .9952f;
            if (tail[j].gain < .00025f) tail[j].clip = NULL;
        }
        float v = value*gain;
        out[i] = v>1.f||v<-1.f ? tanhf(v) : v;
    }
    while (tails && !tail[tails-1].clip) tails--;
    while (lifts && up[lifts-1].pos >= up[lifts-1].clip->end) lifts--;
    if (benchmark && !benchmarked) {
        benchmarked = 1;
        fprintf(bench,"# %u\n",frames);
        fflush(bench);
    }
    d->chunk->offset = 0;
    d->chunk->stride = sizeof(float);
    d->chunk->size = frames*sizeof(float);
    pw_stream_queue_buffer(stream,b);
}

static void preview(void *data, int fd, uint32_t mask) {
    (void)data;
    unsigned char code;
    if (mask & (SPA_IO_ERR | SPA_IO_HUP) || read(fd,&code,1) != 1) exit(0);
    if (code >= 155) { atomic_store(&volume,(code-155)*2); return; }
    submit(code,code != 0,NULL,micros());
}

static void stop(void *data, int signal) {
    (void)signal;
    *(int *)data = 0;
    pw_main_loop_quit(loop);
}

static void ready(void *data, enum pw_stream_state old, enum pw_stream_state state, const char *error) {
    if (state == PW_STREAM_STATE_ERROR || (state == PW_STREAM_STATE_UNCONNECTED && old >= PW_STREAM_STATE_CONNECTING)) {
        if (error) fprintf(stderr,"pipewire: %s\n",error);
        pw_main_loop_quit(loop);
        return;
    }
    if (data && state == PW_STREAM_STATE_STREAMING) {
        puts("ready");
        fflush(stdout);
    }
}

static const struct pw_stream_events callbacks = {
    PW_VERSION_STREAM_EVENTS, .state_changed = ready, .process = render
};

int main(int argc, char **argv) {
    if (argc < 3) return 1;
    count = atoi(argv[1]);
    if (count < 1 || count > argc-2) return 1;
    packs = calloc(argc-2,sizeof *packs);
    if (!packs) return 1;
    tracing = getenv("YAP_TRACE") != NULL;
    const char *benchpath = getenv("YAP_BENCH");
    if (benchpath && *benchpath) {
        bench = fopen(benchpath,"w");
        benchmark = bench != NULL;
        if (bench) setvbuf(bench,NULL,_IOLBF,0);
    }
    for (int i=0; i<argc-2; i++) {
        struct pack *pack = &packs[i];
        char *spec = argv[i+2];
        pack->name = strsep(&spec,":");
        int offset = 0;
        if (!spec || sscanf(spec,"%d:%f:%d:%n",&pack->count,&pack->gain,&pack->keyed,&offset)!=3 ||
            !offset || pack->count < 1 || pack->count > 256 || (pack->keyed && pack->count < 26)) return 1;
        pack->bag.last = -1;
        if (load(pack)) {
            fprintf(stderr,"cannot load %s\n",pack->name);
            return 1;
        }
        spec += offset;
        while (spec && *spec) {
            int code = atoi(strsep(&spec,","));
            if (code < 1 || code > KEY_MAX) return 1;
            bindings[code] = pack;
        }
    }
    total = argc-2;
    if (getenv("YAP_MAP")) parsemap(getenv("YAP_MAP"));
    const char *mousearg = getenv("YAP_MOUSEPACK");
    if (mousearg) {
        int index = atoi(mousearg);
        if (index > 0 && index <= total) mousepack = &packs[index-1];
    }
    if (getenv("YAP_PITCH")) {
        float value = atof(getenv("YAP_PITCH"));
        if (isfinite(value) && value > 0) {
            int percent = (int)(value*100 + .5f);
            atomic_store(&pitchpct,percent<50 ? 50 : percent>200 ? 200 : percent);
        }
    }
    char *levels = getenv("YAP_MIX");
    if (levels) {
        if (count > layers) return 1;
        mixed = 1;
        for (int j=0; j<count; j++) {
            if (!levels) return 1;
            weights[j] = atof(strsep(&levels,","));
        }
    }
    if (getenv("YAP_RELEASE")) release = &packs[total-1];
    seed = (unsigned)micros() | 1;
    int demo = getenv("YAP_PREVIEW") != NULL;
    pw_init(NULL,NULL);
    loop = pw_main_loop_new(NULL);
    if (!loop) return 1;
    struct pw_loop *l = pw_main_loop_get_loop(loop);
    loop_ = l;
    stdin_ctl.fd = fifo_ctl.fd = -1;
    int status = 1;
    if (!demo) {
        if (!pw_loop_add_signal(l,SIGTERM,stop,&status) || !pw_loop_add_signal(l,SIGINT,stop,&status)) return 1;
        const char *level = getenv("YAP_VOLUME");
        if (level && *level) {
            char *end;
            long percent = strtol(level,&end,10);
            if (!*end && percent >= 0 && percent <= 100) atomic_store(&volume,percent);
        }
        lockfd = open(".",O_RDONLY|O_DIRECTORY);
        if (lockfd<0) return 1;
        restrictpath = getenv("YAP_DEVICE");
        if (restrictpath && !*restrictpath) restrictpath = NULL;
        scan();
        rescan_timer = pw_loop_add_timer(l,rescan,NULL);
        if (rescan_timer) {
            struct timespec first = {.tv_sec = 3, .tv_nsec = 0};
            struct timespec interval = {.tv_sec = 3, .tv_nsec = 0};
            pw_loop_update_timer(l,rescan_timer,&first,&interval,false);
        }
    } else if (!pw_loop_add_io(l,STDIN_FILENO,SPA_IO_IN,false,preview,NULL)) return 1;
    statfile = getenv("YAP_STATS");
    if (statfile && !*statfile) statfile = NULL;
    if (statfile) {
        FILE *file = fopen(statfile,"r");
        if (file) { if (fscanf(file,"%lu",&hits)!=1) hits = 0; fclose(file); }
        char path[PATH_MAX];
        snprintf(path,sizeof path,"%s.day",statfile);
        file = fopen(path,"r");
        if (file) {
            char date[16];
            unsigned long value = 0;
            if (fscanf(file,"%15s %lu",date,&value)==2) {
                snprintf(statday,sizeof statday,"%s",date);
                dayhits = value;
            }
            fclose(file);
        }
    }
    struct stat stdininfo;
    if (!demo && fstat(STDIN_FILENO,&stdininfo) == 0 && S_ISFIFO(stdininfo.st_mode)) {
        stdin_ctl.source = pw_loop_add_io(l,STDIN_FILENO,SPA_IO_IN,false,app,&stdin_ctl);
        if (!stdin_ctl.source) return 1;
    }
    ctlpath = getenv("YAP_CTL");
    if (!demo) openctl();
    const char *name = demo ? "yap-preview" : "yap";
    stream = pw_stream_new_simple(l,name,pw_properties_new(
        PW_KEY_MEDIA_TYPE,"Audio", PW_KEY_MEDIA_CATEGORY,"Playback",
        PW_KEY_MEDIA_ROLE,"Game", PW_KEY_NODE_LATENCY,"128/48000",
        PW_KEY_NODE_NAME,name, PW_KEY_APP_NAME,"yap",
        PW_KEY_APP_PROCESS_BINARY,"yap", PW_KEY_NODE_DESCRIPTION,"yap typing sounds",
        NULL), &callbacks,demo ? l : NULL);
    uint8_t buf[1024];
    struct spa_pod_builder builder = SPA_POD_BUILDER_INIT(buf,sizeof buf);
    const struct spa_pod *format = spa_format_audio_raw_build(&builder, SPA_PARAM_EnumFormat,
        &SPA_AUDIO_INFO_RAW_INIT(.format=SPA_AUDIO_FORMAT_F32,.rate=48000,
                                 .channels=1,.position={SPA_AUDIO_CHANNEL_MONO}));
    if (!stream || pw_stream_connect(stream,PW_DIRECTION_OUTPUT,PW_ID_ANY,
        PW_STREAM_FLAG_RT_PROCESS|PW_STREAM_FLAG_AUTOCONNECT|PW_STREAM_FLAG_MAP_BUFFERS,&format,1)<0) return 1;
    pw_main_loop_run(loop);
    flush();
    return status;
}
