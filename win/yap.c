#define INITGUID
#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <ksmedia.h>
#include <commctrl.h>
#include <endpointvolume.h>
#include <shellapi.h>
#include <shlobj.h>
#include <wchar.h>
#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <stdint.h>

#define CLASSNAME L"YapControl"
#define MUTEXNAME L"Local\\yap-engine"
#define FRAME WM_APP + 1
#define RELOAD WM_APP + 2
#define TICK 1
#define MAXPACK 512
#define MAXBOARD 16
#define MAXVOICE 4

typedef struct {
    float *data;
    int start, end, rate;
} clip;

typedef struct {
    unsigned remaining;
    int last;
} bag;

typedef struct {
    wchar_t name[64];
    int count, keyed, dialer, balatro;
    float gain;
    clip *clips;
    bag bag;
} pack;

typedef struct {
    clip *c;
    double pos, step;
    float gain;
} voice;

typedef struct {
    wchar_t key[64];
    wchar_t name[64];
    int pack;
} board;

static pack *packs;
static int total;
static board boards[MAXBOARD];
static int nboards;
static wchar_t homedir[MAX_PATH];
static wchar_t voicesdir[MAX_PATH];
static wchar_t statefile[MAX_PATH];
static unsigned seed = 1;
static volatile LONG volume = 100;
static volatile LONG pitch = 100;
static volatile LONG quiet = 0;
static volatile LONG sinkmuted = 0;
static volatile LONG64 latest;
static volatile LONG64 lifted;
static volatile LONG pendingclick = -1;
static int releasepack = -1;
static int mousepack = -1;
static int wantrelease, wantmouse;
static voice current[MAXVOICE], tail[MAXVOICE], up, tick;
static int voices, mixed;
static float weights[MAXVOICE];

static IAudioClient *client;
static IAudioRenderClient *sink;
static HANDLE audioevent;
static WAVEFORMATEX *wave;
static UINT32 framesmax;
static int pcm16, channels, devrate;
static volatile LONG playing;
static HWND control;
static HANDLE renderthread;

static int64_t micros(void) {
    LARGE_INTEGER freq, now;
    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&now);
    return (int64_t)(now.QuadPart * 1000000 / freq.QuadPart);
}

static uint64_t event(int code, int p, int64_t when) {
    return (((uint64_t)(when / 1000)) << 19) | ((uint64_t)(p & 511) << 10) | (uint64_t)(code & 1023);
}

static int64_t stampof(uint64_t e) {
    return (int64_t)(e >> 19);
}

static unsigned roll(void) {
    seed ^= seed << 13;
    seed ^= seed >> 17;
    seed ^= seed << 5;
    return seed;
}

static const char *show(const wchar_t *text) {
    static char buffers[4][MAX_PATH * 4];
    static int turn;
    char *out = buffers[turn++ & 3];
    WideCharToMultiByte(CP_UTF8, 0, text ? text : L"", -1, out, sizeof buffers[0], NULL, NULL);
    return out;
}

static int draw(bag *b, int size) {
    if (size < 2) return 0;
    if (size >= 32) {
        int i;
        do i = roll() % size; while (i == b->last);
        return b->last = i;
    }
    if (!b->remaining) b->remaining = (1u << size) - 1;
    int i;
    do i = roll() % size; while (i == b->last || !(b->remaining & (1u << i)));
    b->remaining &= ~(1u << i);
    b->last = i;
    return i;
}

static void trim(clip *c, int rate) {
    c->rate = rate;
    c->start = 0;
    while (c->start < c->end && fabsf(c->data[c->start]) < .008f) c->start++;
    if (c->start >= c->end) {
        c->start = 0;
        return;
    }
    if (c->start > 8) c->start -= 8;
}

static int readwav(const wchar_t *path, clip *out) {
    HANDLE file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    if (file == INVALID_HANDLE_VALUE) return -1;
    DWORD size = GetFileSize(file, NULL), got = 0;
    if (size < 44 || size > 64u * 1024 * 1024) {
        CloseHandle(file);
        return -1;
    }
    unsigned char *raw = (unsigned char *)malloc(size);
    if (!raw || !ReadFile(file, raw, size, &got, NULL) || got != size) {
        free(raw);
        CloseHandle(file);
        return -1;
    }
    CloseHandle(file);
    if (memcmp(raw, "RIFF", 4) || memcmp(raw + 8, "WAVE", 4)) {
        free(raw);
        return -1;
    }
    int rate = 0, bits = 0, chans = 0, format = 0;
    DWORD offset = 12, bytes = 0;
    unsigned char *data = NULL;
    while (offset + 8 <= size) {
        DWORD len = (DWORD)raw[offset + 4] | ((DWORD)raw[offset + 5] << 8) |
                    ((DWORD)raw[offset + 6] << 16) | ((DWORD)raw[offset + 7] << 24);
        unsigned char *body = raw + offset + 8;
        if (!memcmp(raw + offset, "fmt ", 4) && len >= 16) {
            format = body[0] | (body[1] << 8);
            chans = body[2] | (body[3] << 8);
            rate = (int)((DWORD)body[4] | ((DWORD)body[5] << 8) | ((DWORD)body[6] << 16) | ((DWORD)body[7] << 24));
            bits = body[14] | (body[15] << 8);
        } else if (!memcmp(raw + offset, "data", 4)) {
            data = body;
            bytes = len > size - (offset + 8) ? size - (offset + 8) : len;
        }
        offset += 8 + len + (len & 1);
    }
    if (!data || format != 1 || bits != 16 || chans != 1 || rate < 8000 || rate > 96000) {
        free(raw);
        return -1;
    }
    int frames = (int)(bytes / 2);
    if (frames <= 0) {
        free(raw);
        return -1;
    }
    if (frames > rate * 5) frames = rate * 5;
    out->data = (float *)malloc(sizeof(float) * (size_t)frames);
    if (!out->data) {
        free(raw);
        return -1;
    }
    for (int i = 0; i < frames; i++)
        out->data[i] = (float)(short)(data[i * 2] | (data[i * 2 + 1] << 8)) / 32768.f;
    out->end = frames;
    free(raw);
    trim(out, rate);
    return 0;
}

static void freebank(void) {
    for (int i = 0; i < total; i++) {
        for (int j = 0; j < packs[i].count; j++) free(packs[i].clips[j].data);
        free(packs[i].clips);
    }
    free(packs);
    packs = NULL;
    total = 0;
    nboards = 0;
    releasepack = mousepack = -1;
    memset(current, 0, sizeof current);
    memset(tail, 0, sizeof tail);
    voices = 0;
}

static int clipcount(const wchar_t *dir) {
    wchar_t pattern[MAX_PATH];
    swprintf(pattern, MAX_PATH, L"%s\\*.wav", dir);
    WIN32_FIND_DATAW found;
    HANDLE search = FindFirstFileW(pattern, &found);
    if (search == INVALID_HANDLE_VALUE) return 0;
    int count = 0;
    do {
        if (!(found.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) count++;
    } while (count <= 300 && FindNextFileW(search, &found));
    FindClose(search);
    return count;
}

static void slug(const wchar_t *in, wchar_t *out, size_t size) {
    size_t j = 0;
    int gap = 0;
    for (; *in && j + 1 < size; in++) {
        wchar_t c = (wchar_t)towlower(*in);
        if ((c >= L'a' && c <= L'z') || (c >= L'0' && c <= L'9')) {
            out[j++] = c;
            gap = 0;
        } else if (j && !gap) {
            out[j++] = L'-';
            gap = 1;
        }
    }
    while (j && out[j - 1] == L'-') j--;
    out[j] = 0;
}

static float packgain(const wchar_t *dir) {
    wchar_t path[MAX_PATH];
    swprintf(path, MAX_PATH, L"%s\\pack.json", dir);
    FILE *file = _wfopen(path, L"rb");
    if (!file) return 1.f;
    char text[8192];
    size_t got = fread(text, 1, sizeof text - 1, file);
    fclose(file);
    text[got] = 0;
    const char *found = strstr(text, "\"gain\"");
    if (!found) return 1.f;
    found = strchr(found, ':');
    if (!found) return 1.f;
    float gain = (float)atof(found + 1);
    if (!(gain > .1f)) return 1.f;
    return gain > 2.f ? 2.f : gain;
}

static int exists(const wchar_t *path) {
    return GetFileAttributesW(path) != INVALID_FILE_ATTRIBUTES;
}

static int loadpack(pack *p, const wchar_t *dir, const wchar_t *name) {
    wcsncpy(p->name, name, 63);
    p->name[63] = 0;
    wchar_t probe[MAX_PATH];
    swprintf(probe, MAX_PATH, L"%s\\a.wav", dir);
    p->keyed = exists(probe);
    p->dialer = !wcscmp(name, L"dialer");
    p->balatro = !wcscmp(name, L"balatro");
    p->gain = packgain(dir);
    p->bag.last = -1;
    int count = clipcount(dir);
    if (count < 1 || count > 256) return -1;
    p->clips = (clip *)calloc((size_t)count, sizeof(clip));
    if (!p->clips) return -1;
    p->count = count;
    for (int i = 0; i < count; i++) {
        wchar_t path[MAX_PATH];
        if (p->keyed) {
            wchar_t letter[2] = {(wchar_t)(L'a' + i), 0};
            swprintf(path, MAX_PATH, L"%s\\%s.wav", dir, letter);
        } else {
            swprintf(path, MAX_PATH, L"%s\\%d.wav", dir, i);
        }
        if (readwav(path, &p->clips[i])) {
            p->count = i + 1;
            return -1;
        }
    }
    return 0;
}

static int findpack(const wchar_t *name) {
    for (int i = 0; i < total; i++) if (!wcscmp(packs[i].name, name)) return i;
    return -1;
}

static int addpack(const wchar_t *name) {
    if (!name || !*name) return -1;
    if (!packs || total >= MAXPACK) return -1;
    wchar_t clean[64], dir[MAX_PATH];
    slug(name, clean, 64);
    if (!clean[0]) return -1;
    int existing = findpack(clean);
    if (existing >= 0) return existing;
    swprintf(dir, MAX_PATH, L"%s\\%s", voicesdir, clean);
    if (!exists(dir)) return -1;
    if (loadpack(&packs[total], dir, clean)) return -1;
    total++;
    return total - 1;
}

static int keyval(const char *key, wchar_t *out, size_t size) {
    FILE *file = _wfopen(statefile, L"rb");
    if (!file) return 0;
    char line[512];
    int found = 0;
    while (fgets(line, sizeof line, file)) {
        char *eq = strchr(line, '=');
        if (!eq) continue;
        *eq = 0;
        if (strcmp(line, key)) continue;
        char *value = eq + 1;
        char *end = value + strlen(value);
        while (end > value && (end[-1] == '\n' || end[-1] == '\r' || end[-1] == ' ')) *--end = 0;
        MultiByteToWideChar(CP_UTF8, 0, value, -1, out, (int)size);
        found = 1;
        break;
    }
    fclose(file);
    return found;
}

static int keynum(const char *key, int fallback) {
    wchar_t text[64];
    if (!keyval(key, text, 64)) return fallback;
    return _wtoi(text);
}

static int writestate(void) {
    wchar_t temp[MAX_PATH];
    swprintf(temp, MAX_PATH, L"%s.tmp", statefile);
    FILE *file = _wfopen(temp, L"wb");
    if (!file) return -1;
    fprintf(file, "volume=%ld\n", (long)volume);
    fprintf(file, "pitch=%ld\n", (long)pitch);
    fprintf(file, "quiet=%ld\n", (long)quiet);
    fprintf(file, "mouse=%d\n", wantmouse);
    fprintf(file, "release=%d\n", wantrelease);
    for (int i = 0; i < nboards; i++) {
        if (!boards[i].name[0]) continue;
        fprintf(file, "board.%ls=%ls\n", boards[i].key, boards[i].name);
    }
    fclose(file);
    MoveFileExW(temp, statefile, MOVEFILE_REPLACE_EXISTING);
    return 0;
}

static void loadnames(void) {
    nboards = 0;
    FILE *file = _wfopen(statefile, L"rb");
    if (!file) return;
    char line[512];
    while (fgets(line, sizeof line, file)) {
        if (nboards >= MAXBOARD) break;
        char *eq = strchr(line, '=');
        if (!eq || strncmp(line, "board.", 6)) continue;
        *eq = 0;
        char *value = eq + 1;
        char *end = value + strlen(value);
        while (end > value && (end[-1] == '\n' || end[-1] == '\r' || end[-1] == ' ')) *--end = 0;
        if (!*value) continue;
        MultiByteToWideChar(CP_UTF8, 0, line + 6, -1, boards[nboards].key, 64);
        MultiByteToWideChar(CP_UTF8, 0, value, -1, boards[nboards].name, 64);
        boards[nboards].pack = -1;
        nboards++;
    }
    fclose(file);
}

static void loadboards(void) {
    loadnames();
    for (int i = 0; i < nboards; i++) boards[i].pack = addpack(boards[i].name);
}

static int boardpack(const wchar_t *key) {
    if (!key || !*key) return 0;
    for (int i = 0; i < nboards; i++)
        if (!_wcsicmp(boards[i].key, key)) return boards[i].pack + 1;
    return 0;
}

static int readvoice(wchar_t *out, size_t size) {
    wchar_t path[MAX_PATH];
    swprintf(path, MAX_PATH, L"%s\\voice", homedir);
    out[0] = 0;
    FILE *file = _wfopen(path, L"rb");
    if (!file) return 0;
    char line[128];
    int found = 0;
    if (fgets(line, sizeof line, file)) {
        char *eq = strchr(line, '=');
        char *value = eq ? eq + 1 : line;
        char *end = value + strlen(value);
        while (end > value && (end[-1] == '\n' || end[-1] == '\r' || end[-1] == ' ')) *--end = 0;
        if (*value) {
            MultiByteToWideChar(CP_UTF8, 0, value, -1, out, (int)size);
            found = 1;
        }
    }
    fclose(file);
    return found;
}

static void writevoice(const wchar_t *name) {
    wchar_t path[MAX_PATH], temp[MAX_PATH];
    swprintf(path, MAX_PATH, L"%s\\voice", homedir);
    swprintf(temp, MAX_PATH, L"%s\\voice.tmp", homedir);
    FILE *file = _wfopen(temp, L"wb");
    if (!file) return;
    fprintf(file, "YAP_MODE=%ls\n", name);
    fclose(file);
    MoveFileExW(temp, path, MOVEFILE_REPLACE_EXISTING);
}

static int mkdirs(const wchar_t *path) {
    wchar_t copy[MAX_PATH];
    wcsncpy(copy, path, MAX_PATH - 1);
    copy[MAX_PATH - 1] = 0;
    for (wchar_t *p = copy + 3; *p; p++) {
        if (*p != L'\\') continue;
        *p = 0;
        CreateDirectoryW(copy, NULL);
        *p = L'\\';
    }
    CreateDirectoryW(copy, NULL);
    return exists(copy) ? 0 : -1;
}

static void locate(void) {
    wchar_t base[MAX_PATH] = L"";
    DWORD got = GetEnvironmentVariableW(L"YAP_HOME", base, MAX_PATH);
    if (!got) {
        got = GetEnvironmentVariableW(L"LOCALAPPDATA", base, MAX_PATH);
        if (got) wcscat_s(base, MAX_PATH, L"\\yap");
    }
    if (!got) {
        GetModuleFileNameW(NULL, base, MAX_PATH);
        wchar_t *slash = wcsrchr(base, L'\\');
        if (slash) *slash = 0;
    }
    wcsncpy(homedir, base, MAX_PATH - 1);
    swprintf(voicesdir, MAX_PATH, L"%s\\voices", homedir);
    swprintf(statefile, MAX_PATH, L"%s\\state.ini", homedir);
    if (!exists(voicesdir)) {
        wchar_t there[MAX_PATH];
        GetModuleFileNameW(NULL, there, MAX_PATH);
        wchar_t *slash = wcsrchr(there, L'\\');
        if (slash) {
            *slash = 0;
            swprintf(voicesdir, MAX_PATH, L"%s\\voices", there);
        }
    }
}

static int readstate(void) {
    volume = keynum("volume", 100);
    pitch = keynum("pitch", 100);
    quiet = keynum("quiet", 0);
    wantmouse = keynum("mouse", 0);
    wantrelease = keynum("release", 0);
    if (volume < 0) volume = 0;
    if (volume > 100) volume = 100;
    if (pitch < 50) pitch = 50;
    if (pitch > 200) pitch = 200;
    return 0;
}

static int loadall(void) {
    readstate();
    wchar_t name[64];
    if (!readvoice(name, 64)) wcscpy(name, L"red");
    packs = (pack *)calloc(MAXPACK, sizeof(pack));
    if (!packs) return -1;
    int chosen = addpack(name);
    if (chosen < 0) chosen = addpack(L"red");
    if (chosen < 0) chosen = addpack(L"animalese");
    if (chosen < 0) {
        fprintf(stderr, "no packs in %s\n", show(voicesdir));
        return -1;
    }
    if (chosen) {
        pack swap = packs[0];
        packs[0] = packs[chosen];
        packs[chosen] = swap;
    }
    loadboards();
    if (wantrelease) {
        wchar_t target[80];
        swprintf(target, 80, L"%s-release", packs[0].name);
        releasepack = addpack(target);
        if (releasepack < 0) releasepack = addpack(L"red-release");
    }
    if (wantmouse) mousepack = addpack(L"mouse");
    return 0;
}

static voice start(pack *p, int key, float gain) {
    int index;
    if (p->balatro && p->count > 1) index = roll() % 5 ? 0 : 1 + draw(&p->bag, p->count - 1);
    else if (p->dialer && key >= '0' && key <= '9') index = key - '0';
    else if (p->keyed && p->count == 29) {
        if (key == ' ') index = 26;
        else if (key == '\n') index = 27;
        else if (key == 8) index = 28;
        else index = key >= 'a' && key <= 'z' ? key - 'a' : 0;
    } else if (p->keyed) index = key >= 'a' && key <= 'z' ? key - 'a' : 0;
    else index = draw(&p->bag, p->count);
    if (index < 0 || index >= p->count) index = 0;
    clip *c = &p->clips[index];
    double speed = p->dialer ? 1.0 : exp2((roll() / (double)UINT32_MAX - .5) * .1);
    voice v = {c, c->start, speed * pitch * .01 * (devrate ? c->rate / (double)devrate : 1), p->gain * gain};
    return v;
}

static float sample(voice *v) {
    if (!v->c) return 0;
    int i = (int)v->pos;
    if (i < 0 || i + 1 >= v->c->end) {
        v->c = NULL;
        return 0;
    }
    float *p = v->c->data + i;
    float x = p[0] + (p[1] - p[0]) * (float)(v->pos - i);
    v->pos += v->step;
    return x * v->gain;
}

static void mix(float *out, int frames) {
    uint64_t stamp = (uint64_t)InterlockedExchange64(&latest, 0);
    static int64_t pressed;
    if (stamp) pressed = stampof(stamp);
    int64_t age = micros() / 1000 - pressed;
    if (age > 700) voices = 0;
    if (stamp && age < 40) {
        int key = (int)(stamp & 1023);
        int direct = (int)((stamp >> 10) & 511) - 1;
        pack *chosen = direct >= 0 && direct < total ? &packs[direct] : &packs[0];
        voices = mixed ? total : 1;
        for (int j = 0; j < MAXVOICE; j++) {
            tail[j] = current[j];
            current[j] = (voice){0};
            if (j >= voices) continue;
            if (mixed && j < total) current[j] = start(&packs[j], key, weights[j]);
            else current[j] = start(chosen, key, 1);
        }
    }
    uint64_t lift = (uint64_t)InterlockedExchange64(&lifted, 0);
    if (releasepack >= 0 && lift && micros() / 1000 - stampof(lift) < 40)
        up = start(&packs[releasepack], (int)(lift & 1023), .45f);
    int click = (int)InterlockedExchange(&pendingclick, -1);
    if (mousepack >= 0 && click >= 0 && click < packs[mousepack].count) {
        clip *c = &packs[mousepack].clips[click];
        tick = (voice){c, c->start, pitch * .01 * (devrate ? c->rate / (double)devrate : 1), packs[mousepack].gain};
    }
    float gain = (quiet || sinkmuted) ? 0.f : volume * .01f;
    for (int i = 0; i < frames; i++) {
        float value = sample(&up) + sample(&tick);
        for (int j = 0; j < voices; j++) {
            value += sample(&current[j]) + sample(&tail[j]);
            tail[j].gain *= .9952f;
            if (tail[j].gain < .00025f) tail[j].c = NULL;
        }
        float v = value * gain;
        out[i] = v > 1.f || v < -1.f ? tanhf(v) : v;
    }
}

static DWORD WINAPI renderloop(void *data) {
    (void)data;
    float mono[8192];
    while (playing) {
        if (WaitForSingleObject(audioevent, 200) != WAIT_OBJECT_0) continue;
        UINT32 pad = 0;
        if (FAILED(IAudioClient_GetCurrentPadding(client, &pad))) break;
        UINT32 frames = framesmax > pad ? framesmax - pad : 0;
        if (!frames) continue;
        if (frames > 8192) frames = 8192;
        BYTE *buffer = NULL;
        if (FAILED(IAudioRenderClient_GetBuffer(sink, frames, &buffer))) break;
        mix(mono, (int)frames);
        for (UINT32 i = 0; i < frames; i++) {
            float v = mono[i];
            for (int c = 0; c < channels; c++) {
                if (pcm16) ((short *)buffer)[i * channels + c] = (short)(v * 32767.f);
                else ((float *)buffer)[i * channels + c] = v;
            }
        }
        IAudioRenderClient_ReleaseBuffer(sink, frames, 0);
    }
    return 0;
}

static int openaudio(void) {
    IMMDeviceEnumerator *list = NULL;
    IMMDevice *device = NULL;
    if (FAILED(CoInitializeEx(NULL, COINIT_MULTITHREADED))) return -1;
    if (FAILED(CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL,
                                &IID_IMMDeviceEnumerator, (void **)&list)))
        return -1;
    int code = -1;
    if (SUCCEEDED(IMMDeviceEnumerator_GetDefaultAudioEndpoint(list, eRender, eConsole, &device)) &&
        SUCCEEDED(IMMDevice_Activate(device, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)&client)) &&
        SUCCEEDED(IAudioClient_GetMixFormat(client, &wave))) {
        pcm16 = wave->wBitsPerSample == 16;
        channels = wave->nChannels;
        devrate = (int)wave->nSamplesPerSec;
        WAVEFORMATEX *format = wave;
        if ((pcm16 || wave->wBitsPerSample == 32) && channels >= 1 &&
            SUCCEEDED(IAudioClient_Initialize(client, AUDCLNT_SHAREMODE_SHARED,
                                              AUDCLNT_STREAMFLAGS_EVENTCALLBACK, 100000, 0, format, NULL))) {
            audioevent = CreateEventW(NULL, FALSE, FALSE, NULL);
            if (audioevent && SUCCEEDED(IAudioClient_SetEventHandle(client, audioevent)) &&
                SUCCEEDED(IAudioClient_GetBufferSize(client, &framesmax)) &&
                SUCCEEDED(IAudioClient_GetService(client, &IID_IAudioRenderClient, (void **)&sink)) &&
                SUCCEEDED(IAudioClient_Start(client)))
                code = 0;
        }
    }
    if (device) IMMDevice_Release(device);
    IMMDeviceEnumerator_Release(list);
    return code;
}

static void closeaudio(void) {
    if (client) {
        IAudioClient_Stop(client);
        IAudioClient_Release(client);
        client = NULL;
    }
    if (sink) {
        IAudioRenderClient_Release(sink);
        sink = NULL;
    }
    if (audioevent) {
        CloseHandle(audioevent);
        audioevent = NULL;
    }
    if (wave) {
        CoTaskMemFree(wave);
        wave = NULL;
    }
}

static void sinkmute(void) {
    IMMDeviceEnumerator *list = NULL;
    IMMDevice *device = NULL;
    IAudioEndpointVolume *level = NULL;
    if (FAILED(CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL,
                                &IID_IMMDeviceEnumerator, (void **)&list)))
        return;
    if (SUCCEEDED(IMMDeviceEnumerator_GetDefaultAudioEndpoint(list, eRender, eConsole, &device)) &&
        SUCCEEDED(IMMDevice_Activate(device, &IID_IAudioEndpointVolume, CLSCTX_ALL, NULL, (void **)&level))) {
        BOOL mute = FALSE;
        if (SUCCEEDED(IAudioEndpointVolume_GetMute(level, &mute)))
            InterlockedExchange(&sinkmuted, mute ? 1 : 0);
        IAudioEndpointVolume_Release(level);
    }
    if (device) IMMDevice_Release(device);
    IMMDeviceEnumerator_Release(list);
}

static void devicekey(HANDLE raw, wchar_t *out, size_t size) {
    wchar_t name[1024];
    UINT bytes = sizeof name;
    out[0] = 0;
    if (GetRawInputDeviceInfoW(raw, RIDI_DEVICENAME, name, &bytes) <= 0) return;
    wchar_t *vid = wcsstr(name, L"VID_");
    wchar_t *pid = wcsstr(name, L"PID_");
    if (!vid || !pid || wcslen(vid) < 8 || wcslen(pid) < 8) return;
    swprintf(out, size, L"%.4s:%.4s", vid + 4, pid + 4);
    for (wchar_t *c = out; *c; c++) *c = (wchar_t)towlower(*c);
}

static wchar_t *deviceof(HANDLE raw) {
    static struct {
        HANDLE handle;
        wchar_t key[64];
        int done;
    } cache[MAXBOARD];
    static int used;
    for (int i = 0; i < used; i++)
        if (cache[i].handle == raw) return cache[i].key;
    if (used >= MAXBOARD) used = 0;
    cache[used].handle = raw;
    devicekey(raw, cache[used].key, 64);
    cache[used].done = 1;
    return cache[used++].key;
}

static int keychar(int vk, int scan, wchar_t *out) {
    BYTE state[256];
    memset(state, 0, sizeof state);
    if (GetKeyState(VK_SHIFT) & 0x8000) state[VK_SHIFT] = 0x80;
    if (GetKeyState(VK_CONTROL) & 0x8000) state[VK_CONTROL] = 0x80;
    if (GetKeyState(VK_MENU) & 0x8000) state[VK_MENU] = 0x80;
    wchar_t text[8];
    int got = ToUnicodeEx((UINT)vk, (UINT)scan, state, text, 8, 0x04, GetKeyboardLayout(0));
    if (got != 1) return 0;
    *out = (wchar_t)towlower(text[0]);
    return 1;
}

static void statsbump(void);

static void deliver(int vk, int scan, int up, HANDLE device) {
    if (vk == VK_SHIFT || vk == VK_LSHIFT || vk == VK_RSHIFT || vk == VK_CONTROL ||
        vk == VK_LCONTROL || vk == VK_RCONTROL || vk == VK_MENU || vk == VK_LMENU ||
        vk == VK_RMENU || vk == VK_LWIN || vk == VK_RWIN || vk == VK_CAPITAL ||
        vk == VK_TAB || vk == VK_ESCAPE)
        return;
    wchar_t c = 0;
    if (vk == VK_BACK) c = 8;
    else if (vk == VK_RETURN) c = '\n';
    else if (vk == VK_SPACE) c = ' ';
    else if (!keychar(vk, scan, &c)) return;
    if (c < 32 || c == 127) return;
    if (up && releasepack < 0) return;
    int index = boardpack(deviceof(device));
    int64_t now = micros();
    InterlockedExchange64(up ? &lifted : &latest, (LONG64)event(c, index, now));
    if (!up) statsbump();
}

static int mousedeliver(unsigned short flags) {
    int slot = -1;
    if (flags & RI_MOUSE_LEFT_BUTTON_DOWN) slot = 0;
    else if (flags & RI_MOUSE_RIGHT_BUTTON_DOWN) slot = 1;
    else if (flags & RI_MOUSE_MIDDLE_BUTTON_DOWN) slot = 2;
    else if (flags & RI_MOUSE_WHEEL) {
        short delta = (short)(flags >> 8);
        if (delta) slot = delta > 0 ? 3 : 4;
    }
    if (slot >= 0) InterlockedExchange(&pendingclick, slot);
    return slot >= 0;
}

static LRESULT CALLBACK window(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    switch (message) {
    case WM_INPUT: {
        BYTE buffer[256];
        UINT size = sizeof buffer;
        if (GetRawInputData((HRAWINPUT)lparam, RID_INPUT, buffer, &size, sizeof(RAWINPUTHEADER)) != size)
            return 0;
        RAWINPUT *raw = (RAWINPUT *)buffer;
        if (raw->header.dwType == RIM_TYPEKEYBOARD) {
            int up = (raw->data.keyboard.Flags & RI_KEY_BREAK) != 0;
            int scan = raw->data.keyboard.MakeCode;
            if (raw->data.keyboard.Flags & RI_KEY_E0) scan |= 0x100;
            deliver(raw->data.keyboard.VKey, scan, up, raw->header.hDevice);
        } else if (raw->header.dwType == RIM_TYPEMOUSE) {
            mousedeliver(raw->data.mouse.usButtonFlags);
        }
        return 0;
    }
    case WM_TIMER:
        sinkmute();
        return 0;
    case WM_APP + 3:
        InterlockedExchange(&volume, (LONG)wparam);
        return 0;
    case WM_APP + 4:
        InterlockedExchange(&pitch, (LONG)wparam);
        return 0;
    case WM_APP + 5:
        InterlockedExchange(&quiet, (LONG)wparam);
        return 0;
    case WM_CLOSE:
        PostQuitMessage(0);
        return 0;
    default:
        return DefWindowProcW(hwnd, message, wparam, lparam);
    }
}

static int hook(void) {
    WNDCLASSW cls = {0};
    cls.lpfnWndProc = window;
    cls.hInstance = GetModuleHandleW(NULL);
    cls.lpszClassName = CLASSNAME;
    if (!RegisterClassW(&cls)) return -1;
    control = CreateWindowExW(0, CLASSNAME, L"yap", 0, 0, 0, 0, 0,
                              HWND_MESSAGE, NULL, GetModuleHandleW(NULL), NULL);
    if (!control) return -1;
    RAWINPUTDEVICE rid[2];
    rid[0].usUsagePage = 1;
    rid[0].usUsage = 6;
    rid[0].dwFlags = RIDEV_INPUTSINK;
    rid[0].hwndTarget = control;
    rid[1].usUsagePage = 1;
    rid[1].usUsage = 2;
    rid[1].dwFlags = RIDEV_INPUTSINK;
    rid[1].hwndTarget = control;
    if (!RegisterRawInputDevices(rid, 2, sizeof(RAWINPUTDEVICE))) return -1;
    SetTimer(control, TICK, 500, NULL);
    return 0;
}

static void enumerate(void) {
    UINT count = 0;
    GetRawInputDeviceList(NULL, &count, sizeof(RAWINPUTDEVICELIST));
    if (!count) return;
    RAWINPUTDEVICELIST *list = (RAWINPUTDEVICELIST *)malloc(count * sizeof *list);
    if (!list) return;
    count = GetRawInputDeviceList(list, &count, sizeof(RAWINPUTDEVICELIST));
    int index = 0;
    for (UINT i = 0; i < count; i++) {
        if (list[i].dwType != RIM_TYPEKEYBOARD) continue;
        wchar_t name[1024], key[64];
        UINT bytes = sizeof name;
        name[0] = 0;
        GetRawInputDeviceInfoW(list[i].hDevice, RIDI_DEVICENAME, name, &bytes);
        devicekey(list[i].hDevice, key, 64);
        index++;
        const wchar_t *packof = L"-";
        for (int b = 0; b < nboards; b++)
            if (!_wcsicmp(boards[b].key, key) && boards[b].name[0]) packof = boards[b].name;
        printf("%2d  %-40s  %-12s  %s\n", index, show(name), show(key), show(packof));
    }
    free(list);
}

static void statsbump(void) {
    static unsigned long buffer, daybuffer;
    static char day[16];
    static int primed;
    char today[16];
    time_t now = time(NULL);
    struct tm stamp;
    localtime_s(&stamp, &now);
    strftime(today, sizeof today, "%Y-%m-%d", &stamp);
    wchar_t path[MAX_PATH];
    if (!primed) {
        primed = 1;
        swprintf(path, MAX_PATH, L"%s\\count", homedir);
        FILE *file = _wfopen(path, L"rb");
        if (file) {
            if (fscanf(file, "%lu", &buffer) != 1) buffer = 0;
            fclose(file);
        }
        swprintf(path, MAX_PATH, L"%s\\count.day", homedir);
        file = _wfopen(path, L"rb");
        if (file) {
            char line[64];
            if (fgets(line, sizeof line, file)) {
                char date[16];
                unsigned long value = 0;
                if (sscanf(line, "%15s %lu", date, &value) == 2) {
                    snprintf(day, sizeof day, "%s", date);
                    daybuffer = value;
                }
            }
            fclose(file);
        }
    }
    if (strcmp(day, today)) {
        snprintf(day, sizeof day, "%s", today);
        daybuffer = 0;
    }
    buffer++;
    daybuffer++;
    if (buffer % 32) return;
    swprintf(path, MAX_PATH, L"%s\\count", homedir);
    FILE *file = _wfopen(path, L"wb");
    if (file) {
        fprintf(file, "%lu\n", buffer);
        fclose(file);
    }
    swprintf(path, MAX_PATH, L"%s\\count.day", homedir);
    file = _wfopen(path, L"wb");
    if (file) {
        fprintf(file, "%s %lu\n", day, daybuffer);
        fclose(file);
    }
}

static int running(void) {
    HANDLE mutex = OpenMutexW(SYNCHRONIZE, FALSE, MUTEXNAME);
    if (!mutex) return 0;
    CloseHandle(mutex);
    return 1;
}

static HWND find(void) {
    return FindWindowExW(HWND_MESSAGE, NULL, CLASSNAME, NULL);
}

static void notify(int id, int value) {
    HWND hwnd = find();
    if (hwnd) SendMessageW(hwnd, WM_APP + id, (WPARAM)value, 0);
}

static void reload(void) {
    HWND hwnd = find();
    if (hwnd) SendMessageW(hwnd, RELOAD, 0, 0);
}

static void halt(void) {
    InterlockedExchange(&playing, 0);
    if (renderthread) {
        WaitForSingleObject(renderthread, 1000);
        CloseHandle(renderthread);
        renderthread = NULL;
    }
}

static int run(void) {
    HANDLE mutex = CreateMutexW(NULL, TRUE, MUTEXNAME);
    if (!mutex) return 1;
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
        CloseHandle(mutex);
        return 0;
    }
    if (loadall()) {
        ReleaseMutex(mutex);
        CloseHandle(mutex);
        return 1;
    }
    if (openaudio()) {
        fprintf(stderr, "no audio device\n");
        freebank();
        ReleaseMutex(mutex);
        CloseHandle(mutex);
        return 1;
    }
    if (hook()) {
        fprintf(stderr, "raw input unavailable\n");
        closeaudio();
        freebank();
        ReleaseMutex(mutex);
        CloseHandle(mutex);
        return 1;
    }
    seed = (unsigned)micros() | 1;
    InterlockedExchange(&playing, 1);
    renderthread = CreateThread(NULL, 0, renderloop, NULL, 0, NULL);
    MSG message;
    while (GetMessageW(&message, NULL, 0, 0) > 0) {
        if (message.message == RELOAD) {
            halt();
            freebank();
            loadall();
            InterlockedExchange(&playing, 1);
            renderthread = CreateThread(NULL, 0, renderloop, NULL, 0, NULL);
            continue;
        }
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }
    halt();
    closeaudio();
    freebank();
    ReleaseMutex(mutex);
    CloseHandle(mutex);
    return 0;
}

static void usage(void) {
    printf("yap windows 0.4.0  every key makes a sound\n\n");
    printf("yap                      run it, this is what starts at login\n");
    printf("yap <pack>               pick a pack\n");
    printf("yap list                 packs you have\n");
    printf("yap volume [n]           master volume, 0 to 100\n");
    printf("yap pitch [n]            pitch, 50 to 200\n");
    printf("yap quiet on|off         silence while the sink is muted\n");
    printf("yap release on|off       a sound when a key comes back up\n");
    printf("yap mouse on|off         clicks and wheel ticks\n");
    printf("yap device               keyboards it can see, and their packs\n");
    printf("yap device <n> <pack>    one board gets its own pack\n");
    printf("yap device auto          forget the per board packs\n");
    printf("yap stats [reset]        keystrokes\n");
    printf("yap stop                 stop the running copy\n");
    printf("yap install              copy to LOCALAPPDATA, start with windows\n");
    printf("yap uninstall            remove the login entry, keep your packs\n");
    printf("yap gui                  the settings window, same as double click\n");
    printf("yap doctor               what is missing, if it is quiet\n");
    printf("yap selftest             packs, wav, mix and state, no audio\n");
    printf("yap version              print the version\n");
}

static int folders(void) {
    wchar_t pattern[MAX_PATH];
    swprintf(pattern, MAX_PATH, L"%s\\*", voicesdir);
    WIN32_FIND_DATAW found;
    HANDLE search = FindFirstFileW(pattern, &found);
    if (search == INVALID_HANDLE_VALUE) return 0;
    int count = 0;
    do {
        if (!(found.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) continue;
        if (found.cFileName[0] == L'.') continue;
        if (!wcscmp(found.cFileName, L"mouse")) continue;
        count++;
    } while (FindNextFileW(search, &found));
    FindClose(search);
    return count;
}

static int autostart(void) {
    wchar_t value[MAX_PATH + 32];
    DWORD size = sizeof value;
    if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run",
                     L"yap", RRF_RT_REG_SZ, NULL, value, &size) != ERROR_SUCCESS)
        return 0;
    return value[0] != 0;
}

static int audiodevice(void) {
    IMMDeviceEnumerator *list = NULL;
    IMMDevice *device = NULL;
    int ok = 0;
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL,
                                &IID_IMMDeviceEnumerator, (void **)&list)))
        return 0;
    if (SUCCEEDED(IMMDeviceEnumerator_GetDefaultAudioEndpoint(list, eRender, eConsole, &device))) ok = 1;
    if (device) IMMDevice_Release(device);
    IMMDeviceEnumerator_Release(list);
    return ok;
}

static int doctor(void) {
    int bad = 0;
    readstate();
    int packshere = folders();
    printf("%s  packs      %d in %s\n", packshere ? "ok  " : "FAIL", packshere, show(voicesdir));
    if (!packshere) {
        bad++;
        printf("fix   run yap install, or put the voices folder next to yap.exe\n");
    }
    int audio = audiodevice();
    printf("%s  audio      %s\n", audio ? "ok  " : "FAIL", audio ? "default output device" : "no output device");
    if (!audio) bad++;
    int alive = running();
    printf("%s  engine     %s\n", alive ? "ok  " : "FAIL", alive ? "running" : "not running");
    if (!alive) {
        bad++;
        printf("fix   yap play, or yap install to start it with windows\n");
    }
    int auto_ = autostart();
    printf("%s  autostart  %s\n", auto_ ? "ok  " : "FAIL", auto_ ? "HKCU Run value" : "not set");
    if (!auto_) {
        bad++;
        printf("fix   yap install\n");
    }
    printf("%s  state      %s\n", exists(statefile) ? "ok  " : "ok  ", show(statefile));
    if (!exists(statefile)) printf("fix   yap volume 70 writes it\n");
    return bad ? 1 : 0;
}

static int list(void) {
    wchar_t pattern[MAX_PATH];
    swprintf(pattern, MAX_PATH, L"%s\\*", voicesdir);
    WIN32_FIND_DATAW found;
    HANDLE search = FindFirstFileW(pattern, &found);
    if (search == INVALID_HANDLE_VALUE) {
        printf("no packs in %s\n", show(voicesdir));
        return 1;
    }
    int count = 0;
    do {
        if (!(found.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) continue;
        if (found.cFileName[0] == L'.') continue;
        if (!wcscmp(found.cFileName, L"mouse")) continue;
        printf("%s\n", show(found.cFileName));
        count++;
    } while (FindNextFileW(search, &found));
    FindClose(search);
    printf("%d packs\n", count);
    return count ? 0 : 1;
}

static void copyfolder(const wchar_t *from, const wchar_t *to) {
    mkdirs(to);
    wchar_t pattern[MAX_PATH];
    swprintf(pattern, MAX_PATH, L"%s\\*", from);
    WIN32_FIND_DATAW found;
    HANDLE search = FindFirstFileW(pattern, &found);
    if (search == INVALID_HANDLE_VALUE) return;
    do {
        if (found.cFileName[0] == L'.') continue;
        wchar_t source[MAX_PATH], target[MAX_PATH];
        swprintf(source, MAX_PATH, L"%s\\%s", from, found.cFileName);
        swprintf(target, MAX_PATH, L"%s\\%s", to, found.cFileName);
        if (found.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) copyfolder(source, target);
        else CopyFileW(source, target, FALSE);
    } while (FindNextFileW(search, &found));
    FindClose(search);
}

static void startself(const wchar_t *args) {
    wchar_t exe[MAX_PATH], line[MAX_PATH + 32];
    GetModuleFileNameW(NULL, exe, MAX_PATH);
    swprintf(line, MAX_PATH + 32, L"\"%s\" %s", exe, args);
    STARTUPINFOW info = {0};
    info.cb = sizeof info;
    PROCESS_INFORMATION child;
    if (CreateProcessW(NULL, line, NULL, NULL, FALSE, DETACHED_PROCESS, NULL, NULL, &info, &child)) {
        CloseHandle(child.hThread);
        CloseHandle(child.hProcess);
    }
}

static int install(void) {
    wchar_t home[MAX_PATH], exe[MAX_PATH], target[MAX_PATH];
    if (!GetEnvironmentVariableW(L"LOCALAPPDATA", home, MAX_PATH)) {
        printf("no LOCALAPPDATA\n");
        return 1;
    }
    wcscat_s(home, MAX_PATH, L"\\yap");
    GetModuleFileNameW(NULL, exe, MAX_PATH);
    swprintf(target, MAX_PATH, L"%s\\yap.exe", home);
    mkdirs(home);
    if (_wcsicmp(exe, target) && !CopyFileW(exe, target, FALSE)) {
        printf("could not copy yap.exe into %s\n", show(home));
        return 1;
    }
    wchar_t there[MAX_PATH];
    GetModuleFileNameW(NULL, there, MAX_PATH);
    wchar_t *slash = wcsrchr(there, L'\\');
    if (slash) *slash = 0;
    wchar_t from[MAX_PATH], dest[MAX_PATH];
    swprintf(from, MAX_PATH, L"%s\\voices", there);
    swprintf(dest, MAX_PATH, L"%s\\voices", home);
    if (exists(from) && _wcsicmp(from, dest)) copyfolder(from, dest);
    HKEY key;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run",
                        0, NULL, 0, KEY_SET_VALUE, NULL, &key, NULL) == ERROR_SUCCESS) {
        wchar_t command[MAX_PATH + 32];
        swprintf(command, MAX_PATH + 32, L"\"%s\" play", target);
        RegSetValueExW(key, L"yap", 0, REG_SZ, (const BYTE *)command,
                       (DWORD)((wcslen(command) + 1) * sizeof(wchar_t)));
        RegCloseKey(key);
    }
    startself(L"play");
    printf("installed in %s, it starts with windows\n", show(home));
    return 0;
}

static int uninstall(void) {
    HKEY key;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run",
                      0, KEY_SET_VALUE, &key) == ERROR_SUCCESS) {
        RegDeleteValueW(key, L"yap");
        RegCloseKey(key);
    }
    HWND hwnd = find();
    if (hwnd) SendMessageW(hwnd, WM_CLOSE, 0, 0);
    for (int i = 0; i < 40 && running(); i++) Sleep(50);
    wchar_t home[MAX_PATH];
    if (GetEnvironmentVariableW(L"LOCALAPPDATA", home, MAX_PATH)) {
        wcscat_s(home, MAX_PATH, L"\\yap");
        printf("login entry removed, packs kept in %s\n", show(home));
    }
    return 0;
}

static int selftest(void) {
    int checks = 0, failed = 0;
    wchar_t temp[MAX_PATH], file[MAX_PATH];
    GetTempPathW(MAX_PATH, temp);
    swprintf(file, MAX_PATH, L"%s\\yap-selftest.wav", temp);
    HANDLE out = CreateFileW(file, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL);
    if (out != INVALID_HANDLE_VALUE) {
        unsigned char header[44] = {'R','I','F','F'};
        unsigned rate = 22050, bytes = 220 * 2, riff = 36 + bytes, fmt = 16, byterate = rate * 2;
        unsigned short pcm = 1, mono = 1, bits = 16, align = 2;
        memcpy(header + 4, &riff, 4);
        memcpy(header + 8, "WAVEfmt ", 8);
        memcpy(header + 16, &fmt, 4);
        memcpy(header + 20, &pcm, 2);
        memcpy(header + 22, &mono, 2);
        memcpy(header + 24, &rate, 4);
        memcpy(header + 28, &byterate, 4);
        memcpy(header + 32, &align, 2);
        memcpy(header + 34, &bits, 2);
        memcpy(header + 36, "data", 4);
        memcpy(header + 40, &bytes, 4);
        DWORD wrote = 0;
        WriteFile(out, header, 44, &wrote, NULL);
        short samples[220];
        for (int i = 0; i < 220; i++) samples[i] = (short)(sin(i * .3) * 8000);
        WriteFile(out, samples, sizeof samples, &wrote, NULL);
        CloseHandle(out);
    }
    clip test;
    memset(&test, 0, sizeof test);
    if (!readwav(file, &test) && test.end == 220 && test.rate == 22050) {
        checks++;
        printf("ok    wav read\n");
    } else {
        failed++;
        printf("FAIL  wav read\n");
    }
    free(test.data);
    DeleteFileW(file);
    readstate();
    wchar_t name[64];
    if (!readvoice(name, 64)) wcscpy(name, L"red");
    packs = (pack *)calloc(MAXPACK, sizeof(pack));
    int chosen = addpack(name);
    if (chosen < 0) chosen = addpack(L"animalese");
    if (chosen < 0) chosen = addpack(L"red");
    if (!chosen) chosen = 0;
    if (chosen >= 0 && packs[chosen].count > 0 && packs[chosen].clips[0].end > 0 &&
        packs[chosen].clips[0].rate == 22050) {
        checks++;
        printf("ok    pack load, %d clips from %s\n", packs[chosen].count, show(voicesdir));
    } else {
        failed++;
        printf("FAIL  pack load in %s\n", show(voicesdir));
    }
    if (chosen >= 0) {
        devrate = 48000;
        volume = 100;
        quiet = 0;
        sinkmuted = 0;
        memset(current, 0, sizeof current);
        memset(tail, 0, sizeof tail);
        voices = 1;
        current[0] = start(&packs[chosen], 'a', 1);
        float buffer[480];
        memset(buffer, 0, sizeof buffer);
        mix(buffer, 480);
        float peak = 0;
        for (int i = 0; i < 480; i++) if (fabsf(buffer[i]) > peak) peak = fabsf(buffer[i]);
        if (peak > 0) {
            checks++;
            printf("ok    mix, peak %.3f\n", peak);
        } else {
            failed++;
            printf("FAIL  mix produced silence\n");
        }
    }
    uint64_t packed = event('a', 7, 123456789);
    if ((int)(packed & 1023) == 'a' && (int)((packed >> 10) & 511) == 7 && stampof(packed) == 123456) {
        checks++;
        printf("ok    event word\n");
    } else {
        failed++;
        printf("FAIL  event word\n");
    }
    wchar_t probe[MAX_PATH], saved[MAX_PATH];
    swprintf(probe, MAX_PATH, L"%s\\state.selftest", homedir);
    wcscpy(saved, statefile);
    wcscpy(statefile, probe);
    volume = 42;
    pitch = 111;
    quiet = 1;
    wantmouse = 1;
    writestate();
    volume = 0;
    pitch = 0;
    quiet = 0;
    wantmouse = 0;
    readstate();
    if (volume == 42 && pitch == 111 && quiet == 1 && wantmouse == 1) {
        checks++;
        printf("ok    state roundtrip\n");
    } else {
        failed++;
        printf("FAIL  state roundtrip\n");
    }
    DeleteFileW(probe);
    wcscpy(statefile, saved);
    freebank();
    if (failed) {
        printf("%d checks, %d failed\n", checks + failed, failed);
        return 1;
    }
    printf("%d checks, all good\n", checks);
    return 0;
}

static HWND guilist, guivolume, guipitch, guiquiet, guirelease, guimouse, guiauto, guistatus;
static wchar_t guipacks[MAXPACK][64];
static int guicount;

static int byname(const void *a, const void *b) {
    return _wcsicmp((const wchar_t *)a, (const wchar_t *)b);
}

static void guiload(void) {
    guicount = 0;
    wchar_t pattern[MAX_PATH];
    swprintf(pattern, MAX_PATH, L"%s\\*", voicesdir);
    WIN32_FIND_DATAW found;
    HANDLE search = FindFirstFileW(pattern, &found);
    if (search == INVALID_HANDLE_VALUE) return;
    do {
        if (!(found.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) continue;
        if (found.cFileName[0] == L'.') continue;
        if (!wcscmp(found.cFileName, L"mouse")) continue;
        if (guicount >= MAXPACK) break;
        wcsncpy(guipacks[guicount++], found.cFileName, 63);
    } while (FindNextFileW(search, &found));
    FindClose(search);
    qsort(guipacks, (size_t)guicount, sizeof guipacks[0], byname);
}

static void guiselect(const wchar_t *name) {
    for (int i = 0; i < guicount; i++)
        if (!_wcsicmp(guipacks[i], name)) {
            SendMessageW(guilist, LB_SETCURSEL, (WPARAM)i, 0);
            return;
        }
}

static void guiapply(void) {
    LRESULT picked = SendMessageW(guilist, LB_GETCURSEL, 0, 0);
    if (picked >= 0 && picked < guicount) writevoice(guipacks[picked]);
    volume = (LONG)SendMessageW(guivolume, TBM_GETPOS, 0, 0);
    pitch = (LONG)SendMessageW(guipitch, TBM_GETPOS, 0, 0);
    quiet = SendMessageW(guiquiet, BM_GETCHECK, 0, 0) == BST_CHECKED;
    wantrelease = SendMessageW(guirelease, BM_GETCHECK, 0, 0) == BST_CHECKED;
    wantmouse = SendMessageW(guimouse, BM_GETCHECK, 0, 0) == BST_CHECKED;
    mkdirs(homedir);
    writestate();
    int enable = SendMessageW(guiauto, BM_GETCHECK, 0, 0) == BST_CHECKED;
    HKEY key;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run",
                        0, NULL, 0, KEY_SET_VALUE, NULL, &key, NULL) == ERROR_SUCCESS) {
        if (enable) {
            wchar_t exe[MAX_PATH], command[MAX_PATH + 32];
            GetModuleFileNameW(NULL, exe, MAX_PATH);
            swprintf(command, MAX_PATH + 32, L"\"%s\" play", exe);
            RegSetValueExW(key, L"yap", 0, REG_SZ, (const BYTE *)command,
                           (DWORD)((wcslen(command) + 1) * sizeof(wchar_t)));
        } else {
            RegDeleteValueW(key, L"yap");
        }
        RegCloseKey(key);
    }
    reload();
    SetWindowTextW(guistatus, running() ? L"saved, it is running" : L"saved, run yap play to hear it");
}

static LRESULT CALLBACK guiwindow(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    switch (message) {
    case WM_CREATE: {
        HFONT font = (HFONT)GetStockObject(DEFAULT_GUI_FONT);
        guilist = CreateWindowExW(WS_EX_CLIENTEDGE, L"LISTBOX", L"",
                                  WS_CHILD | WS_VISIBLE | WS_VSCROLL | LBS_NOTIFY,
                                  16, 16, 200, 330, hwnd, (HMENU)100, NULL, NULL);
        CreateWindowExW(0, L"STATIC", L"volume", WS_CHILD | WS_VISIBLE, 232, 18, 80, 18, hwnd, NULL, NULL, NULL);
        guivolume = CreateWindowExW(0, TRACKBAR_CLASSW, L"", WS_CHILD | WS_VISIBLE | TBS_HORZ,
                                    232, 38, 300, 32, hwnd, (HMENU)101, NULL, NULL);
        SendMessageW(guivolume, TBM_SETRANGE, TRUE, MAKELPARAM(0, 100));
        CreateWindowExW(0, L"STATIC", L"pitch", WS_CHILD | WS_VISIBLE, 232, 76, 80, 18, hwnd, NULL, NULL, NULL);
        guipitch = CreateWindowExW(0, TRACKBAR_CLASSW, L"", WS_CHILD | WS_VISIBLE | TBS_HORZ,
                                   232, 96, 300, 32, hwnd, (HMENU)102, NULL, NULL);
        SendMessageW(guipitch, TBM_SETRANGE, TRUE, MAKELPARAM(50, 200));
        guiquiet = CreateWindowExW(0, L"BUTTON", L"quiet while the sink is muted",
                                   WS_CHILD | WS_VISIBLE | BS_AUTOCHECKBOX, 232, 140, 300, 22, hwnd, NULL, NULL, NULL);
        guirelease = CreateWindowExW(0, L"BUTTON", L"sound when a key comes back up",
                                     WS_CHILD | WS_VISIBLE | BS_AUTOCHECKBOX, 232, 166, 300, 22, hwnd, NULL, NULL, NULL);
        guimouse = CreateWindowExW(0, L"BUTTON", L"mouse clicks and wheel",
                                   WS_CHILD | WS_VISIBLE | BS_AUTOCHECKBOX, 232, 192, 300, 22, hwnd, NULL, NULL, NULL);
        guiauto = CreateWindowExW(0, L"BUTTON", L"start with windows",
                                  WS_CHILD | WS_VISIBLE | BS_AUTOCHECKBOX, 232, 218, 300, 22, hwnd, NULL, NULL, NULL);
        CreateWindowExW(0, L"BUTTON", L"apply", WS_CHILD | WS_VISIBLE | BS_DEFPUSHBUTTON,
                        232, 254, 100, 30, hwnd, (HMENU)IDOK, NULL, NULL);
        CreateWindowExW(0, L"BUTTON", L"close", WS_CHILD | WS_VISIBLE,
                        332, 254, 100, 30, hwnd, (HMENU)IDCANCEL, NULL, NULL);
        guistatus = CreateWindowExW(0, L"STATIC", L"", WS_CHILD | WS_VISIBLE,
                                    16, 356, 520, 20, hwnd, NULL, NULL, NULL);
        for (HWND child = GetWindow(hwnd, GW_CHILD); child; child = GetWindow(child, GW_HWNDNEXT))
            SendMessageW(child, WM_SETFONT, (WPARAM)font, TRUE);
        guiload();
        for (int i = 0; i < guicount; i++)
            SendMessageW(guilist, LB_ADDSTRING, 0, (LPARAM)guipacks[i]);
        readstate();
        wchar_t name[64];
        if (!readvoice(name, 64)) wcscpy(name, L"red");
        guiselect(name);
        SendMessageW(guivolume, TBM_SETPOS, TRUE, volume);
        SendMessageW(guipitch, TBM_SETPOS, TRUE, pitch);
        SendMessageW(guiquiet, BM_SETCHECK, quiet ? BST_CHECKED : BST_UNCHECKED, 0);
        SendMessageW(guirelease, BM_SETCHECK, wantrelease ? BST_CHECKED : BST_UNCHECKED, 0);
        SendMessageW(guimouse, BM_SETCHECK, wantmouse ? BST_CHECKED : BST_UNCHECKED, 0);
        SendMessageW(guiauto, BM_SETCHECK, autostart() ? BST_CHECKED : BST_UNCHECKED, 0);
        SetWindowTextW(guistatus, running() ? L"running" : L"not running, apply saves the settings");
        return 0;
    }
    case WM_COMMAND:
        if (LOWORD(wparam) == IDOK) guiapply();
        else if (LOWORD(wparam) == IDCANCEL) DestroyWindow(hwnd);
        return 0;
    case WM_CLOSE:
        DestroyWindow(hwnd);
        return 0;
    case WM_DESTROY:
        PostQuitMessage(0);
        return 0;
    default:
        return DefWindowProcW(hwnd, message, wparam, lparam);
    }
}

static int gui(void) {
    INITCOMMONCONTROLSEX common = {sizeof common, ICC_BAR_CLASSES};
    InitCommonControlsEx(&common);
    WNDCLASSW cls = {0};
    cls.lpfnWndProc = guiwindow;
    cls.hInstance = GetModuleHandleW(NULL);
    cls.lpszClassName = L"YapGui";
    cls.hCursor = LoadCursorW(NULL, (LPCWSTR)IDC_ARROW);
    cls.hbrBackground = (HBRUSH)(COLOR_BTNFACE + 1);
    if (!RegisterClassW(&cls)) return 1;
    RECT box = {0, 0, 560, 400};
    AdjustWindowRect(&box, WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX, FALSE);
    HWND hwnd = CreateWindowExW(0, L"YapGui", L"yap", WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX,
                                CW_USEDEFAULT, CW_USEDEFAULT, box.right - box.left, box.bottom - box.top,
                                NULL, NULL, GetModuleHandleW(NULL), NULL);
    if (!hwnd) return 1;
    ShowWindow(hwnd, SW_SHOW);
    UpdateWindow(hwnd);
    MSG message;
    while (GetMessageW(&message, NULL, 0, 0) > 0) {
        if (!IsDialogMessageW(hwnd, &message)) {
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
    return 0;
}

static void console(void) {
    HANDLE out = GetStdHandle(STD_OUTPUT_HANDLE);
    if (out && out != INVALID_HANDLE_VALUE) return;
    if (!AttachConsole(ATTACH_PARENT_PROCESS)) return;
    freopen("CONOUT$", "w", stdout);
    freopen("CONOUT$", "w", stderr);
    freopen("CONIN$", "r", stdin);
}

int main(void) {
    locate();
    int count = 0;
    wchar_t **args = CommandLineToArgvW(GetCommandLineW(), &count);
    if (!args) return 1;
    setvbuf(stdout, NULL, _IONBF, 0);
    if (count > 1 && (!wcscmp(args[1], L"play") || !wcscmp(args[1], L"-run"))) {
        LocalFree(args);
        return run();
    }
    if (count == 1) {
        LocalFree(args);
        return gui();
    }
    wchar_t *cmd = args[1];
    int code = 0;
    console();
    if (!wcscmp(cmd, L"version") || !wcscmp(cmd, L"--version")) printf("yap 0.4.0\n");
    else if (!wcscmp(cmd, L"help") || !wcscmp(cmd, L"--help") || !wcscmp(cmd, L"-h")) usage();
    else if (!wcscmp(cmd, L"list")) code = list();
    else if (!wcscmp(cmd, L"doctor")) code = doctor();
    else if (!wcscmp(cmd, L"gui")) code = gui();
    else if (!wcscmp(cmd, L"selftest")) {
        mkdirs(homedir);
        code = selftest();
    } else if (!wcscmp(cmd, L"install")) code = install();
    else if (!wcscmp(cmd, L"uninstall")) code = uninstall();
    else if (!wcscmp(cmd, L"stop")) {
        HWND hwnd = find();
        if (hwnd) {
            SendMessageW(hwnd, WM_CLOSE, 0, 0);
            printf("stopped\n");
        } else printf("not running\n");
    } else if (!wcscmp(cmd, L"volume")) {
        readstate();
        if (count > 2) {
            int value = _wtoi(args[2]);
            if (value < 0 || value > 100) {
                printf("volume 0 to 100\n");
                code = 1;
            } else {
                volume = value;
                writestate();
                notify(3, value);
            }
        }
        printf("volume %ld\n", (long)volume);
    } else if (!wcscmp(cmd, L"pitch")) {
        readstate();
        if (count > 2) {
            int value = _wtoi(args[2]);
            if (value < 50 || value > 200) {
                printf("pitch 50 to 200\n");
                code = 1;
            } else {
                pitch = value;
                writestate();
                notify(4, value);
            }
        }
        printf("pitch %ld\n", (long)pitch);
    } else if (!wcscmp(cmd, L"quiet")) {
        readstate();
        if (count > 2) {
            int on = !_wcsicmp(args[2], L"on");
            quiet = on;
            writestate();
            notify(5, on);
        }
        printf("quiet %s\n", quiet ? "on" : "off");
    } else if (!wcscmp(cmd, L"release")) {
        readstate();
        if (count > 2) {
            wantrelease = !_wcsicmp(args[2], L"on");
            writestate();
            reload();
        }
        printf("release %s\n", wantrelease ? "on" : "off");
    } else if (!wcscmp(cmd, L"mouse")) {
        readstate();
        if (count > 2) {
            wantmouse = !_wcsicmp(args[2], L"on");
            writestate();
            reload();
        }
        printf("mouse %s\n", wantmouse ? "on" : "off");
    } else if (!wcscmp(cmd, L"device")) {
        readstate();
        loadnames();
        if (count == 2) {
            enumerate();
            if (nboards) printf("%d boards have their own pack\n", nboards);
        } else if (!_wcsicmp(args[2], L"auto")) {
            nboards = 0;
            writestate();
            reload();
            printf("device auto\n");
        } else if (count < 4) {
            printf("use yap device, yap device <n> <pack> or yap device auto\n");
            code = 1;
        } else {
            int wanted = _wtoi(args[2]);
            wchar_t name[64], dir[MAX_PATH], key[64] = L"";
            slug(args[3], name, 64);
            swprintf(dir, MAX_PATH, L"%s\\%s", voicesdir, name);
            UINT rawcount = 0;
            GetRawInputDeviceList(NULL, &rawcount, sizeof(RAWINPUTDEVICELIST));
            RAWINPUTDEVICELIST *raw = (RAWINPUTDEVICELIST *)malloc(rawcount * sizeof *raw);
            int index = 0;
            if (raw) {
                GetRawInputDeviceList(raw, &rawcount, sizeof(RAWINPUTDEVICELIST));
                for (UINT i = 0; i < rawcount; i++) {
                    if (raw[i].dwType != RIM_TYPEKEYBOARD) continue;
                    if (++index == wanted) {
                        devicekey(raw[i].hDevice, key, 64);
                        break;
                    }
                }
                free(raw);
            }
            if (wanted < 1 || !*key) {
                printf("no keyboard %d, yap device\n", wanted);
                code = 1;
            } else if (!*name || !exists(dir)) {
                printf("unknown pack, yap list\n");
                code = 1;
            } else {
                int found = 0;
                for (int i = 0; i < nboards; i++)
                    if (!_wcsicmp(boards[i].key, key)) {
                        wcscpy(boards[i].name, name);
                        found = 1;
                    }
                if (!found && nboards < MAXBOARD) {
                    wcscpy(boards[nboards].key, key);
                    wcscpy(boards[nboards].name, name);
                    nboards++;
                }
                writestate();
                reload();
                printf("%s %s\n", show(key), show(name));
            }
        }
    } else if (!wcscmp(cmd, L"stats")) {
        wchar_t file[MAX_PATH];
        swprintf(file, MAX_PATH, L"%s\\count", homedir);
        unsigned long totalhits = 0;
        FILE *handle = _wfopen(file, L"rb");
        if (handle) {
            if (fscanf(handle, "%lu", &totalhits) != 1) totalhits = 0;
            fclose(handle);
        }
        if (count > 2 && !_wcsicmp(args[2], L"reset")) {
            DeleteFileW(file);
            swprintf(file, MAX_PATH, L"%s\\count.day", homedir);
            DeleteFileW(file);
            totalhits = 0;
        }
        printf("keystrokes %lu\n", totalhits);
    } else {
        wchar_t clean[64], dir[MAX_PATH];
        slug(cmd, clean, 64);
        swprintf(dir, MAX_PATH, L"%s\\%s", voicesdir, clean);
        if (!*clean || !exists(dir)) {
            printf("unknown pack, yap list\n");
            code = 1;
        } else {
            mkdirs(homedir);
            writevoice(clean);
            reload();
            printf("%s\n", show(clean));
        }
    }
    LocalFree(args);
    return code;
}
