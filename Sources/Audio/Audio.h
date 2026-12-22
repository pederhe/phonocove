#ifndef PHONOCOVE_AUDIO_H
#define PHONOCOVE_AUDIO_H
#include <stdint.h>
#include <stdbool.h>

typedef struct TYAudio TYAudio;
typedef struct TYPCM TYPCM;

uint32_t tyDevices(uint32_t *devices, uint32_t max);
uint32_t tyDefault(void);
bool tyIdentity(uint32_t id, char *uid, char *name, uint32_t bytes);
bool tySupports(uint32_t id, double rate);
double tyRate(uint32_t id);

// Reader thread only. Do not compare credentials or copy audio into the cache.
typedef struct { uint64_t volume, inode, bytes, modified, nanos; } TYStamp;
bool tyVolumePath(const char *path);
bool tyStamp(const char *path, TYStamp *stamp);

TYAudio *tyCreate(void);
// Call once before setting up AudioUnit or DoP.
void tyBuffer(TYAudio *s, double seconds, uint32_t mib);
uint32_t tyUnderruns(TYAudio *s);
// Source payload compared with the host IOProc output, excluding idle frames.
uint64_t tyVerifiedFrames(TYAudio *s);
bool tyMismatch(TYAudio *s);
void tySeal(TYAudio *s);
uint32_t tyOutputBits(TYAudio *s);
uint32_t tyTransport(TYAudio *s);
// Read-only snapshot of the running session, on the device control queue.
// A zero bit depth means that stream's PCM format could not be determined.
typedef struct {
    double rate;
    uint32_t bits, channels;
    bool floating;
} TYStreamFormat;
typedef struct {
    TYStreamFormat physical, virtualFormat;
    bool hogKnown, exclusive, carrierVerified;
} TYOutputInfo;
TYOutputInfo tyReadOutput(TYAudio *s);
void tyNetwork(TYAudio *s, bool network);
bool tyStarved(TYAudio *s);
void tyDestroy(TYAudio *s);
// Nonblocking. Stop the producer now and let running float PCM render a
// short fade from its ring. Close on the device queue to drain that fade.
void tyCancel(TYAudio *s);
// User pause. Let float PCM ramp out and drain before releasing the device.
// Integer PCM and DoP keep their normal, unmodified stop behavior.
void tyPause(TYAudio *s);
bool tyCancelled(TYAudio *s);
// Queue edit: limit this session to the current item's already-submitted end.
void tyLimit(TYAudio *s, uint64_t end);
bool tyLimited(TYAudio *s);
void tyGain(TYAudio *s, float v);
// 0 success. 1 device unavailable, 2 hog unavailable, 3 AU unavailable, 4 bad configuration.
int tyConfigure(TYAudio *s,uint32_t device,const char *uid,double requested,bool exclusive,bool match);
// DoP requires an explicitly selected USB output. Rate is the PCM carrier in Hz.
// tyCanDoP only checks advertised host formats, without acquiring or changing
// the device. These formats cannot establish that the DAC recognizes DoP.
// Additional errors 5 = incompatible device, 6 = unsafe gain/mute.
bool tyCanDoP(uint32_t device, double rate);
int tyOpenInteger(TYAudio *s, uint32_t device, const char *uid, double rate, uint32_t bits);
uint32_t tyWriteInteger(TYAudio *s,const int32_t *src,uint32_t frames);
TYPCM *tyReadOpenInteger(const char *path, double outputRate,double offset,uint32_t bits);
int tyReadInteger(TYPCM *d,int32_t *samples,uint32_t count);
int tyOpenDoP(TYAudio *s, uint32_t device, const char *uid, double rate);
// Two MSB-first DSD words per frame (L, R). The HAL callback appends the marker.
uint32_t tyWriteDoP(TYAudio *s, const uint16_t *interleaved, uint32_t frames);
double tyOutputRate(TYAudio *s);
int tyBegin(TYAudio *s);
int tyHealth(TYAudio *s);
void tyClose(TYAudio *s);
uint64_t tyPlayed(TYAudio *s);
uint64_t tySubmitted(TYAudio *s);
uint32_t tySpace(TYAudio *s);
void tyPut(TYAudio *s, const float *src, uint32_t frames);
uint32_t tyTailMS(TYAudio *s);

TYPCM *tyReadOpen(const char *path, double outputRate,double absoluteOffset);
int tyRead(TYPCM *d, float *samples, uint32_t count);
void tyReadClose(TYPCM *d);

typedef struct TYMeter TYMeter;
typedef struct {
    double peak,crest,treble;
    uint64_t clipped;
    int32_t bits;
    const uint32_t *bins;
    uint64_t plateaus;
} TYReport;
TYMeter *tyMeterCreate(double rate);
bool tyMeterAdd(TYMeter *m,const float *pcm,const int32_t *integer,uint32_t count,int bits);
TYReport tyMeterFinish(TYMeter *m);
void tyMeterFree(TYMeter *m);

#endif
