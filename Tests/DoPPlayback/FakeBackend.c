#include "FakeBackend.h"
#include <assert.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

struct TYAudio { int flag; };
struct TYPCM { uint32_t remaining,offset; bool numbered; };
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t retryCondition = PTHREAD_COND_INITIALIZER;
#define LOCK() pthread_mutex_lock(&mutex)
#define UNLOCK() pthread_mutex_unlock(&mutex)
static Stats stats;
static int rejectOpen, rejectBegin, lostStamps, brokenReads;
static bool replace, replaced, numbered, starved;
static bool held, shortWrite, detached, holdRetry;
static uint64_t start, limit, period, firstFailedReadNS;
enum { capacity = 65536 };

void fakeReset(uint64_t firstFrame, int openError, int beginError, bool stall, bool failWrite) {
    LOCK();
    assert(stats.created == stats.destroyed);
    stats = (Stats){0};
    start = firstFrame;
    limit = period = firstFailedReadNS = 0;
    rejectOpen = openError;
    rejectBegin = beginError;
    held = stall;
    shortWrite = failWrite;
    detached = replace = replaced = numbered = starved = false;
    lostStamps = brokenReads = 0;
    holdRetry = false;
    UNLOCK();
}
void fakeAdvance(uint64_t n) {
    LOCK();
    assert(held && stats.started && stats.played + n <= stats.frames);
    stats.played += n;
    if (limit && stats.played>limit) stats.played=limit;
    UNLOCK();
}
void fakeDisconnect(void) { LOCK(); detached = true; UNLOCK(); }
Stats fakeStats(void) { LOCK(); Stats snapshot = stats; UNLOCK(); return snapshot; }

uint32_t tyDevices(uint32_t *devices, uint32_t max) {
    if (max < 3) return 0;
    devices[0] = 1; devices[1] = 2; devices[2] = 3; return 3;
}
uint32_t tyDefault(void) { return 2; }
bool tyIdentity(uint32_t id, char *uid, char *name, uint32_t bytes) {
    if (id < 1 || id > 3) return false;
    strlcpy(uid, id == 1 ? "fake-usb" : id == 3 ? "ru7" : "other", bytes);
    strlcpy(name, id == 1 ? "DX5 II" : id == 3 ? "Cayin RU7 Playback" : "Internal", bytes);
    return true;
}
bool tySupports(uint32_t id, double rate) {
    return rate == 44100 || rate == 176400 || (id == 3 && rate == 384000) || tyCanDoP(id, rate);
}
double tyRate(uint32_t id) { return 44100; }
bool tyCanDoP(uint32_t id, double rate) {
    if (id == 3) return rate == 176400 || rate == 352800;
    return id == 1 && (rate == 176400 || rate == 352800 || rate == 705600);
}

TYAudio *tyCreate(void) {
    LOCK(); ++stats.created; UNLOCK();
    return calloc(1, sizeof(TYAudio));
}
void tyDestroy(TYAudio *s) {
    free(s);
    LOCK(); ++stats.destroyed; UNLOCK();
}
static void allowRetryLocked(void) {
    holdRetry = false;
    pthread_cond_broadcast(&retryCondition);
}
void tyCancel(TYAudio *s) { LOCK(); s->flag=1; stats.cancelled++; allowRetryLocked(); UNLOCK(); }
void tyPause(TYAudio *s) {
    LOCK(); stats.paused++; stats.pauseLimit=limit; UNLOCK();
    tyCancel(s);
}
bool tyCancelled(TYAudio *s) { LOCK(); bool cancelled=s->flag; UNLOCK(); return cancelled; }
void tyLimit(TYAudio *s, uint64_t end) { LOCK(); limit=end; UNLOCK(); }
bool tyLimited(TYAudio *s) { LOCK(); bool active=limit!=0; UNLOCK(); return active; }
void fakePeriod(uint64_t len) { LOCK(); period=len; UNLOCK(); }
void tyNetwork(TYAudio *s,bool network) { LOCK(); stats.network=network; UNLOCK(); }
void fakeNetwork(int lost, int broken, bool change) {
    LOCK(); lostStamps=lost; brokenReads=broken; replace=change; holdRetry=true; UNLOCK();
}
void fakeAllowRetry(void) { LOCK(); allowRetryLocked(); UNLOCK(); }
void fakeStarve(void) { LOCK(); starved=true; UNLOCK(); }
bool tyStarved(TYAudio *s) { LOCK(); bool v=starved; UNLOCK(); return v; }
bool tyVolumePath(const char *path) {
    return !strncmp(path,"/Volumes/",9)||strstr(path,".net.dsf");
}
bool tyStamp(const char *path,TYStamp *stamp) {
    assert(tyVolumePath(path));
    LOCK();
    stats.stamps++;
    // Both a failed preflight and a broken read re-check the file stamp on
    // retry. Only the reader waits here, with the stats mutex released.
    if (stats.stamps > 1 && holdRetry) {
        stats.retryWaiting = true;
        while (holdRetry) pthread_cond_wait(&retryCondition, &mutex);
        stats.retryWaiting = false;
    }
    if (stats.cancelled) { UNLOCK(); return false; }
    if(lostStamps>0){ lostStamps--; UNLOCK(); return false; }
    *stamp=(TYStamp){10,replaced?23:22,320000,3333,33};
    UNLOCK();
    return true;
}
void tyGain(TYAudio *s, float v) { LOCK(); stats.gains++; UNLOCK(); }
int tyConfigure(TYAudio *s, uint32_t device, const char *uid, double rate, bool exclusive, bool match) {
    LOCK(); stats.pcmConfigs++; stats.rate = rate; UNLOCK();
    return 0;
}
int tyOpenDoP(TYAudio *s, uint32_t id, const char *uid, double rate) {
    LOCK();
    ++stats.opened;
    stats.rate = rate;
    bool usb = (id == 1 && !strcmp(uid, "fake-usb")) || (id == 3 && !strcmp(uid, "ru7"));
    int error = !usb ? 5 : !tyCanDoP(id, rate) ? 4 : rejectOpen;
    UNLOCK();
    return error;
}
uint32_t tyWriteDoP(TYAudio *s, const uint16_t *data, uint32_t n) {
    LOCK();
    assert(!stats.pcmConfigs && stats.opened == 1 && !rejectOpen);
    assert(n <= capacity - (stats.frames - stats.played));
    if (shortWrite) { UNLOCK(); return n - 1; }
    for (uint64_t i = 0; i < n; i++) {
        uint64_t frame = start + i + stats.frames;
        if (period) frame %= period;
        if (data[2 * i] != (uint16_t)(0x1234 + frame * 37) ||
            data[2 * i + 1] != (uint16_t)(0xAC83 + frame * 61)) ++stats.rejectedSamples;
    }
    stats.frames += n;
    if (!held && stats.started) stats.played = stats.frames;
    UNLOCK();
    return n;
}
double tyOutputRate(TYAudio *s) { return fakeStats().rate; }
int tyBegin(TYAudio *s) {
    LOCK();
    assert(stats.frames > 0);
    stats.started++;
    int err = rejectBegin;
    if (!err && !held) stats.played = stats.frames;
    UNLOCK();
    return err;
}
int tyHealth(TYAudio *s) {
    LOCK(); int status = detached ? 1 : starved ? 7 : 0; UNLOCK();
    return status;
}
void tyClose(TYAudio *s) {
    LOCK();
    if (firstFailedReadNS) {
        stats.failureToCloseSeconds = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - firstFailedReadNS) / 1e9;
    }
    stats.closed++;
    s->flag=1;
    stats.cancelled++;
    allowRetryLocked();
    UNLOCK();
}
uint64_t tyPlayed(TYAudio *s) { return fakeStats().played; }
uint64_t tySubmitted(TYAudio *s) { return fakeStats().frames; }
uint32_t tySpace(TYAudio *s) {
    Stats s0 = fakeStats();
    return (uint32_t)(capacity - (s0.frames - s0.played));
}
void tyPut(TYAudio *s, const float *src, uint32_t frames) {
    LOCK();
    assert((!stats.opened || (rejectOpen && stats.closed)) && frames <= capacity - (stats.frames - stats.played));
    if(numbered) {
        for(uint32_t i=0;i<frames;i++) {
            float expected=(float)(stats.frames+start+i);
            if(src[2*i]!=expected || src[2*i+1]!=-expected)stats.rejectedSamples++;
        }
    }
    stats.pcmWrites++;
    stats.frames += frames;
    if (!held && stats.started) stats.played = stats.frames;
    UNLOCK();
}
uint32_t tyTailMS(TYAudio *s) { return 30; }

TYPCM *tyReadOpen(const char *path, double outputRate, double absoluteOffset) {
    LOCK(); stats.pcmReaders++; UNLOCK();
    TYPCM *reader=calloc(1,sizeof(TYPCM));
    if(!strcmp(path,"/Volumes/Mock/retry.wav")){
        LOCK(); numbered=true; UNLOCK();
        reader->numbered=true;
        reader->offset=(uint32_t)llround(absoluteOffset*outputRate);
        assert(reader->offset<=53200);
        reader->remaining=53200-reader->offset;
    } else reader->remaining=!strcmp(path,"/Volumes/Mock/long.wav")?31600:512;
    return reader;
}
int tyRead(TYPCM *d, float *out, uint32_t count) {
    if (!d->remaining) return 0;
    unsigned n=count<d->remaining?count:d->remaining;
    if(d->numbered){
        if(n>8251)n=8251;
        LOCK();
        if(d->offset>=20000 && brokenReads>0){
            if (!firstFailedReadNS) firstFailedReadNS = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            brokenReads--;replaced=replace;UNLOCK();return -1;
        }
        UNLOCK();
        for(uint32_t i=0;i<n;i++){
            out[2*i]=(float)(d->offset+i);
            out[2*i+1]=-out[2*i];
        }
        d->offset+=n;
    } else memset(out, 0, n * 2 * sizeof(float));
    d->remaining-=n;
    return (int)n;
}
void tyReadClose(TYPCM *d) { free(d); }

void tyBuffer(TYAudio *s,double seconds,uint32_t mib) {}
uint32_t tyOutputBits(TYAudio *s) {return 32;}
TYOutputInfo tyReadOutput(TYAudio *s) {
    Stats state=fakeStats();
    if (!state.started || state.cancelled) return (TYOutputInfo){0};
    TYStreamFormat format={state.rate,32,2,false};
    return (TYOutputInfo){format,format,true,true,state.opened!=0};
}
uint32_t tyUnderruns(TYAudio *s) {return 0;}
uint64_t tyVerifiedFrames(TYAudio *s) {return fakeStats().played;}
bool tyMismatch(TYAudio *s) {return false;}
void tySeal(TYAudio *s) {}
uint32_t tyTransport(TYAudio *s) {return 0;}
int tyOpenInteger(TYAudio *s,uint32_t d,const char *uid,double rate,uint32_t bits) {
    assert(d==1 && !strcmp(uid,"fake-usb") && bits==16 && rate==44100);
    LOCK(); ++stats.opened; stats.rate=rate; UNLOCK();
    return rejectOpen;
}
TYPCM *tyReadOpenInteger(const char *path,double rate,double offset,uint32_t bits) {
    assert(bits==16 && rate==44100);
    TYPCM *reader=calloc(1,sizeof(*reader));
    reader->remaining=512;
    reader->offset=(uint32_t)llround(offset*rate);
    return reader;
}
int tyReadInteger(TYPCM *s,int32_t *out,uint32_t n) {
    if(n>s->remaining) n=s->remaining;
    for(uint32_t i=0;i<n;i++) {
        out[2*i]=(int32_t)(65536*(s->offset+i));
        out[2*i+1]=-out[2*i];
    }
    s->remaining-=n;
    s->offset+=n;
    return (int)n;
}
uint32_t tyWriteInteger(TYAudio *s,const int32_t *out,uint32_t n) {
    LOCK();
    assert(stats.opened==1 && !stats.gains && !stats.pcmConfigs);
    for(uint32_t i=0;i<n;i++){
        int32_t v=65536*((stats.frames+start+i)%512);
        assert(out[2*i]==v && out[2*i+1]==-v);
    }
    stats.frames+=n;
    if(!held && stats.started) stats.played=stats.frames;
    UNLOCK();
    return n;
}
