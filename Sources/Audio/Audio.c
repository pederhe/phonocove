// PhonoCove - Core Audio device ownership and output. No Objective-C/Swift or I/O on
// the real-time HAL render thread. Single producer, single consumer ring in frames.
#include "Audio.h"
#include <CoreAudio/CoreAudio.h>
#include <AudioToolbox/AudioToolbox.h>
#include <stdatomic.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <limits.h>
#include <sys/stat.h>
#include <sys/mount.h>

// Keep the external-volume buffering policy and recognize network shares
// mounted elsewhere. Consult cached mount metadata only, never stat the file.
static bool networkMount(const char *path,const struct statfs *entries,int count) {
    size_t best=0;
    bool remote=false;
    for(int i=0;i<count;i++) {
        const char *mount=entries[i].f_mntonname;
        size_t len=strlen(mount);
        if(len>best && !strncmp(path,mount,len) && (path[len]=='/' || !path[len])) {
            best=len;
            remote=!(entries[i].f_flags & MNT_LOCAL);
        }
    }
    return remote;
}
bool tyVolumePath(const char *path) {
    if(!path)return false;
    if(!strncmp(path,"/Volumes/",9))return true;
    struct statfs *entries=NULL;
    int count=getmntinfo_r_np(&entries,MNT_NOWAIT);
    bool remote=networkMount(path,entries,count);
    free(entries);
    return remote;
}
bool tyStamp(const char *path,TYStamp *stamp) {
    struct stat f;
    if (!path || !stamp || lstat(path,&f) || !S_ISREG(f.st_mode)) return false;
    *stamp=(TYStamp){(uint64_t)f.st_dev,f.st_ino,(uint64_t)f.st_size,
        (uint64_t)f.st_mtimespec.tv_sec,(uint64_t)f.st_mtimespec.tv_nsec};
    return true;
}

static AudioObjectPropertyAddress address(AudioObjectPropertySelector prop) {
    return (AudioObjectPropertyAddress){prop,kAudioObjectPropertyScopeGlobal,kAudioObjectPropertyElementMain};
}
static bool readValue(AudioObjectID d,AudioObjectPropertySelector prop,void *v,UInt32 size) {
    AudioObjectPropertyAddress p=address(prop);
    return AudioObjectGetPropertyData(d,&p,0,NULL,&size,v)==noErr;
}
static bool writeValue(AudioObjectID d,AudioObjectPropertySelector prop,void *v,UInt32 size) {
    AudioObjectPropertyAddress p=address(prop);
    return AudioObjectSetPropertyData(d,&p,0,NULL,size,v)==noErr;
}
static UInt32 readU32(uint32_t d,AudioObjectPropertySelector prop,UInt32 fallback) {
    UInt32 value;
    return readValue(d,prop,&value,sizeof(value)) ? value : fallback;
}
static pid_t owner(uint32_t d) {
    pid_t value;
    return readValue(d,kAudioDevicePropertyHogMode,&value,sizeof(value))?value:-2;
}
static void moveHog(uint32_t d, bool want) {
    // Hog setters are TOGGLES on macOS. Never toggle somebody else's lock.
    pid_t pid=owner(d);
    if ((want && pid==-1) || (!want && pid==getpid())) {
        pid_t value=want?getpid():-1;
        writeValue(d,kAudioDevicePropertyHogMode,&value,sizeof(value));
    }
}
static bool deviceString(uint32_t d,AudioObjectPropertySelector prop,char *dst,uint32_t n) {
    CFStringRef value=NULL;
    if (!readValue(d,prop,&value,sizeof(value)) || !value) return false;
    bool ok=CFStringGetCString(value,dst,n,kCFStringEncodingUTF8);
    CFRelease(value);
    return ok;
}
static UInt32 channels(uint32_t d) {
    AudioObjectPropertyAddress prop={kAudioDevicePropertyStreamConfiguration,
                    kAudioObjectPropertyScopeOutput,kAudioObjectPropertyElementMain};
    UInt32 size=0,n=0;
    if (AudioObjectGetPropertyDataSize(d,&prop,0,NULL,&size)!=noErr || !size) return 0;
    AudioBufferList *b=malloc(size);
    if (!b) return 0;
    if (AudioObjectGetPropertyData(d,&prop,0,NULL,&size,b)==noErr)
        for (UInt32 i=0;i<b->mNumberBuffers;i++) n+=b->mBuffers[i].mNumberChannels;
    free(b); return n;
}
uint32_t tyDevices(uint32_t *dst,uint32_t n) {
    AudioObjectPropertyAddress p=address(kAudioHardwarePropertyDevices);
    UInt32 size=0;
    if (!n || AudioObjectGetPropertyDataSize(kAudioObjectSystemObject,&p,0,NULL,&size)!=noErr || !size) return 0;
    AudioDeviceID *all=malloc(size);
    if (!all) return 0;
    uint32_t m=0;
    if (!AudioObjectGetPropertyData(kAudioObjectSystemObject,&p,0,NULL,&size,all))
        for (UInt32 i=0;i<size/sizeof(*all) && m<n;i++)
            if (channels(all[i]) && readU32(all[i],kAudioDevicePropertyDeviceIsAlive,0)) dst[m++]=all[i];
    free(all);return m;
}
uint32_t tyDefault(void) {
    return readU32(kAudioObjectSystemObject,kAudioHardwarePropertyDefaultOutputDevice,kAudioObjectUnknown);
}
bool tyIdentity(uint32_t id,char *uid,char *name,uint32_t n) {
    return id && deviceString(id,kAudioDevicePropertyDeviceUID,uid,n)
           && deviceString(id,kAudioObjectPropertyName,name,n);
}
double tyRate(uint32_t d) {
    double rate=0;
    return readValue(d,kAudioDevicePropertyNominalSampleRate,&rate,sizeof(rate))?rate:0;
}
bool tySupports(uint32_t d,double rate) {
    AudioObjectPropertyAddress a=address(kAudioDevicePropertyAvailableNominalSampleRates);
    AudioValueRange rates[256];
    UInt32 size=sizeof(rates);
    if (AudioObjectGetPropertyData(d,&a,0,NULL,&size,rates)!=noErr || size>sizeof(rates)) return false;
    for(UInt32 i=0;i<size/sizeof(*rates);i++)
        if (rates[i].mMinimum<=rate && rate<=rates[i].mMaximum) return true;
    return false;
}
static bool switchRate(uint32_t d,double rate) {
    if (fabs(tyRate(d)-rate)<0.1) return true;
    if (!writeValue(d,kAudioDevicePropertyNominalSampleRate,&rate,sizeof(rate))) return false;
    for (unsigned i=0;i<70;i++) {
        usleep(10000);
        if (fabs(tyRate(d)-rate)<0.1) {
            // Allow the driver to republish its stream format before binding the AU.
            usleep(45000); return true;
        }
    }
    return false;
}
typedef struct {
    AudioObjectID object;
    AudioObjectPropertyAddress property;
} TYWatch;

typedef struct {
    AudioStreamID stream;
    AudioStreamBasicDescription physical, virtualFormat, carrier;
    AudioDeviceIOProcID proc;
    char uid[2048];
    bool pcm;
    uint16_t *words;
    int32_t *integer;
    // One checksum per 256 stereo frames. A checkpoint belongs to the
    // final frame of its block, with the same SPSC lifetime as that frame.
    uint64_t *checks, submittedHash, renderedHash;
    uint32_t preamble, marker;
    uint64_t epoch;
    TYWatch watches[24];
    unsigned watchCount;
    _Atomic(bool) ready;
} TYDoP;

typedef enum { TYPlaying, TYStopRequested, TYPauseRequested, TYSilent } TYStopState;

struct TYAudio {
    AudioUnit au;
    TYDoP *dop;
    uint32_t device;
    double oldRate,rate;
    bool hog,needRestore,started,network;
    uint32_t emptyFrames, bufferMiB;
    double bufferSeconds;
    _Atomic(uint32_t) underruns, bits, transport;
    _Atomic(bool) starved;
    float *ring;
    uint32_t capacity,mask;
    uint32_t tailMS;
    // Float PCM only. After startup the render callback owns the envelope.
    float smooth, lastLeft, lastRight;
    uint32_t fadeFrames, fadeOutFrames, fadeOutLeft;
    uint32_t pauseDrainLeft;
    bool releaseLast;
    _Atomic(float) gain;
    _Atomic(TYStopState) stop;
    _Atomic(bool) formatFault;
    _Atomic(uint64_t) head;
    _Atomic(uint64_t) tail;
    _Atomic(uint64_t) limit;
    _Atomic(uint64_t) verified;
    _Atomic(bool) mismatch, sealed;
};
TYAudio *tyCreate(void) {
    TYAudio *s=calloc(1,sizeof(*s));
    if (!s) return NULL;
    atomic_init(&s->underruns,0);atomic_init(&s->bits,0);atomic_init(&s->transport,0);
    atomic_init(&s->starved,false);
    atomic_init(&s->stop,TYPlaying);atomic_init(&s->formatFault,false);
    atomic_init(&s->limit,0);atomic_init(&s->gain,0);atomic_init(&s->head,0);atomic_init(&s->tail,0);
    atomic_init(&s->verified,0);atomic_init(&s->mismatch,false);atomic_init(&s->sealed,false);
    return s;
}
void tyBuffer(TYAudio *s,double seconds,uint32_t mib) {
    s->bufferSeconds=fmax(0,fmin(seconds,86400));
    s->bufferMiB=mib>1024?1024:mib;
}
uint32_t tyUnderruns(TYAudio *s) {return atomic_load(&s->underruns);}
uint64_t tyVerifiedFrames(TYAudio *s) {return atomic_load(&s->verified);}
bool tyMismatch(TYAudio *s) {return atomic_load(&s->mismatch);}
// Last write is published. No more frames are expected during device drain.
void tySeal(TYAudio *s) {
    atomic_store(&s->sealed,true);
    // A short track may have drained before EOF was reported. Acquiring the
    // final head publishes the callback's hash. No later callback can advance.
    uint64_t end=tySubmitted(s);
    if (s->dop && end && tyPlayed(s)==end) {
        if (s->dop->renderedHash!=s->dop->submittedHash) {
            atomic_store(&s->mismatch,true);
            atomic_store(&s->formatFault,true);
        } else atomic_store(&s->verified,end);
    }
}
uint32_t tyOutputBits(TYAudio *s) {return atomic_load(&s->bits);}
uint32_t tyTransport(TYAudio *s) {return atomic_load(&s->transport);}
void tyNetwork(TYAudio *s,bool network) {s->network=network;}
bool tyStarved(TYAudio *s) {return atomic_load(&s->starved);}
// Callback-local clock. Latch a long underrun while the driver is still
// running, so even a late read between two control polls cannot resume.
static void underrun(TYAudio *s,uint32_t actual,uint32_t requested) {
    if (actual>0) s->emptyFrames=0;
    if (actual>=requested || s->rate<=0 || tyStarved(s) || tyLimited(s) || atomic_load(&s->sealed)) return;
    if (!s->emptyFrames) atomic_fetch_add_explicit(&s->underruns,1,memory_order_relaxed);
    s->emptyFrames+=requested-actual;
    if (s->emptyFrames>=(uint32_t)(s->rate*2.5)) atomic_store(&s->starved,true);
}
void tyCancel(TYAudio *s) {
    TYStopState playing=TYPlaying;
    atomic_compare_exchange_strong(&s->stop,&playing,TYStopRequested);
}
void tyPause(TYAudio *s) {
    TYStopState playing=TYPlaying;
    atomic_compare_exchange_strong(&s->stop,&playing,TYPauseRequested);
}
bool tyCancelled(TYAudio *s){return atomic_load(&s->stop)!=TYPlaying;}
void tyLimit(TYAudio *s, uint64_t end) {atomic_store(&s->limit,end);}
bool tyLimited(TYAudio *s) {return atomic_load(&s->limit)!=0;}
// A pending song can be revoked after decoding. Never move either ring
// cursor backwards or discard the end of the song that is still audible.
static uint64_t renderEnd(TYAudio *s,uint64_t head) {
    uint64_t end=atomic_load_explicit(&s->tail,memory_order_acquire);
    uint64_t limit=atomic_load_explicit(&s->limit,memory_order_acquire);
    if (limit && limit<end) return limit>head?limit:head;
    return end;
}
void tyGain(TYAudio *s,float v) {atomic_store(&s->gain,fmaxf(0,fminf(v,1)));}
uint64_t tyPlayed(TYAudio *s){return atomic_load(&s->head);}
uint64_t tySubmitted(TYAudio *s){return atomic_load(&s->tail);}
uint32_t tyTailMS(TYAudio *s){return s->tailMS;}
uint32_t tySpace(TYAudio *s) {return s->capacity-(uint32_t)(tySubmitted(s)-tyPlayed(s));}
void tyPut(TYAudio *s,const float *src,uint32_t frames) {
    if (s->dop || tyCancelled(s) || tyStarved(s)) return;
    uint64_t tail=tySubmitted(s);
    uint32_t i=tail&s->mask;
    if (frames>tySpace(s)) return;
    uint32_t n=s->capacity-i;if(n>frames)n=frames;
    memcpy(s->ring+2*i,src,2*n*sizeof(float));
    if (frames>n)memcpy(s->ring,src+2*n,2*(frames-n)*sizeof(float));
    atomic_store_explicit(&s->tail,tail+frames,memory_order_release);
}
// Smoothstep has zero slope at both ends. Frame counts, not callback sizes,
// determine the transition length. A one-frame tail can only be silenced.
static float fadeLevel(uint32_t index,uint32_t frames) {
    if (frames<=1) return 0;
    float x=(float)index/(float)(frames-1);
    return x*x*(3.0f-2.0f*x);
}
static OSStatus render(void *ctx,AudioUnitRenderActionFlags *flags,const AudioTimeStamp *ts,
                       UInt32 bus,UInt32 n,AudioBufferList *io) {
    (void)ts;(void)bus;
    TYAudio *s=ctx;
    // Acquire the pause request before reading its gapless boundary.
    TYStopState stop=atomic_load(&s->stop);
    uint64_t head=atomic_load_explicit(&s->head,memory_order_relaxed);
    uint64_t end=renderEnd(s,head);
    UInt32 available=(UInt32)(end-head);
    bool pausing=stop==TYPauseRequested;
    bool stopping=pausing || stop==TYStopRequested;
    if (tyStarved(s) || stop==TYSilent) available=0;
    if (stopping) {
        // Never start a cancelled track or wake one already outputting silence.
        // Freeze the current level if a second skip interrupts the fade-in.
        if (!s->fadeOutFrames && head && !s->emptyFrames && !tyStarved(s)) {
            uint32_t frames=pausing ? (uint32_t)(s->rate*0.010+0.5) : s->fadeFrames;
            uint32_t minimum=(uint32_t)(s->rate*0.002+0.5);
            // With less than 2 ms left at a ring or track boundary, release
            // the last output sample instead of cutting to zero in one frame.
            if (pausing && available<minimum && (s->lastLeft || s->lastRight)) {
                s->releaseLast=true;
                s->fadeOutFrames=s->fadeOutLeft=minimum;
            } else {
                s->fadeOutFrames=s->fadeOutLeft=available<frames?available:frames;
                if (head<s->fadeFrames) s->smooth*=fadeLevel((uint32_t)head-1,s->fadeFrames);
            }
        }
        if (s->releaseLast || available>s->fadeOutLeft) available=s->fadeOutLeft;
        // The driver can still have the final ramp queued when it asks
        // for silence. Let its output pipeline drain before acknowledging.
        if (!available && (!pausing || !s->fadeOutFrames || !s->pauseDrainLeft))
            atomic_store(&s->stop,TYSilent);
    }
    if(available>n)available=n;
    if(stop==TYPlaying) underrun(s,available,n);
    if(!io || io->mNumberBuffers!=2 || !io->mBuffers[0].mData || !io->mBuffers[1].mData ||
       io->mBuffers[0].mDataByteSize<sizeof(float)*n || io->mBuffers[1].mDataByteSize<sizeof(float)*n){
        atomic_store(&s->formatFault,true);
        if(io)for(UInt32 ch=0;ch<io->mNumberBuffers;ch++)
            if(io->mBuffers[ch].mData)memset(io->mBuffers[ch].mData,0,io->mBuffers[ch].mDataByteSize);
        *flags|=kAudioUnitRenderAction_OutputIsSilence;return noErr;
    }
    float *left=io->mBuffers[0].mData,*right=io->mBuffers[1].mData;
    float target=atomic_load_explicit(&s->gain,memory_order_relaxed);
    float cur=s->smooth;
    if (available && s->releaseLast) {
        for (UInt32 j=0;j<available;j++) {
            float level=fadeLevel(--s->fadeOutLeft,s->fadeOutFrames);
            left[j]=s->lastLeft*level;
            right[j]=s->lastRight*level;
        }
    } else if(available) {
        float step=stop==TYPlaying?(target-cur)/(float)available:0;
        for(UInt32 j=0;j<available;j++){
            const float *frame=s->ring+2*((head+j)&s->mask);
            cur+=step;
            float level=cur;
            if (stopping) level*=fadeLevel(--s->fadeOutLeft,s->fadeOutFrames);
            else if (head+j<s->fadeFrames) level*=fadeLevel((uint32_t)(head+j),s->fadeFrames);
            // Keep replay gain headroom until after the live volume and fade.
            left[j]=fminf(1,fmaxf(-1,frame[0]*level));
            right[j]=fminf(1,fmaxf(-1,frame[1]*level));
        }
        if (stop==TYPlaying) s->smooth=target;
        atomic_store_explicit(&s->head,head+available,memory_order_release);
    } else *flags|=kAudioUnitRenderAction_OutputIsSilence;
    if(available<n) {
        memset(left+available,0,sizeof(float)*(n-available));
        memset(right+available,0,sizeof(float)*(n-available));
        if (pausing) {
            uint32_t silent=n-available;
            s->pauseDrainLeft-=silent<s->pauseDrainLeft?silent:s->pauseDrainLeft;
        }
    }
    if (stop==TYPlaying && n) {
        s->lastLeft=left[n-1];
        s->lastRight=right[n-1];
    }
    return noErr;
}
// DoP v1.1 uses the top 24 bits of each signed 32-bit sample. The physical
// endpoint AND the format seen by the IOProc must agree: a float/mixing HAL
// channel is not safe even when the DAC advertises the correct sample rate.
static bool sameFormat(const AudioStreamBasicDescription *a,const AudioStreamBasicDescription *b) {
    return a->mSampleRate==b->mSampleRate && a->mFormatID==b->mFormatID &&
           a->mFormatFlags==b->mFormatFlags && a->mBytesPerPacket==b->mBytesPerPacket &&
           a->mFramesPerPacket==b->mFramesPerPacket && a->mBytesPerFrame==b->mBytesPerFrame &&
           a->mChannelsPerFrame==b->mChannelsPerFrame && a->mBitsPerChannel==b->mBitsPerChannel;
}

static bool dopRate(double rate) {
    return rate==176400 || rate==352800 || rate==705600;
}

// Core Audio describes the PCM carrier, not whether the DAC decodes DoP.
// The user confirms that separately for an explicitly selected USB output.
static bool usbDevice(AudioDeviceID d) {
    return d && readU32(d,kAudioDevicePropertyTransportType,0)==kAudioDeviceTransportTypeUSB;
}

static AudioStreamID outputStream(AudioDeviceID d) {
    AudioObjectPropertyAddress a={kAudioDevicePropertyStreams,kAudioObjectPropertyScopeOutput,0};
    AudioStreamID stream=0;
    UInt32 n=0;
    if (AudioObjectGetPropertyDataSize(d,&a,0,NULL,&n)!=noErr || n!=sizeof(stream) ||
        AudioObjectGetPropertyData(d,&a,0,NULL,&n,&stream)!=noErr || n!=sizeof(stream)) return 0;
    return stream;
}

static bool offers(AudioStreamID stream,AudioObjectPropertySelector selector,
                   const AudioStreamBasicDescription *wanted) {
    AudioStreamRangedDescription available[128];
    AudioObjectPropertyAddress a=address(selector);
    UInt32 size=sizeof(available);
    if (AudioObjectGetPropertyData(stream,&a,0,NULL,&size,available)!=noErr || size>sizeof(available)) return false;
    for (UInt32 i=0;i<size/sizeof(*available);i++) {
        if (available[i].mSampleRateRange.mMinimum>wanted->mSampleRate ||
            available[i].mSampleRateRange.mMaximum<wanted->mSampleRate) continue;
        available[i].mFormat.mSampleRate=wanted->mSampleRate;
        if (sameFormat(&available[i].mFormat,wanted)) return true;
    }
    return false;
}

static bool carrierFormat(AudioStreamID stream,double rate,AudioStreamBasicDescription *chosen,UInt32 sourceBits) {
    if (!stream || (!sourceBits && !dopRate(rate))) return false;
    // Prefer native 32-bit containers. 24-bit left-aligned also carries the
    // entire DoP frame; packed 3-byte and right-aligned variants are rejected.
    for (UInt32 bits=32;bits>=24 && bits>=sourceBits;bits-=8) {
        AudioStreamBasicDescription f={
            .mSampleRate=rate,.mFormatID=kAudioFormatLinearPCM,
            .mFormatFlags=kAudioFormatFlagIsNonMixable|kAudioFormatFlagIsSignedInteger|
                         kAudioFormatFlagsNativeEndian|
                         (bits==32?kAudioFormatFlagIsPacked:kAudioFormatFlagIsAlignedHigh),
            .mBytesPerPacket=8,.mFramesPerPacket=1,.mBytesPerFrame=8,
            .mChannelsPerFrame=2,.mBitsPerChannel=bits
        };
        if (offers(stream,kAudioStreamPropertyAvailablePhysicalFormats,&f) &&
            offers(stream,kAudioStreamPropertyAvailableVirtualFormats,&f)) {
            *chosen=f;
            return true;
        }
    }
    return false;
}

bool tyCanDoP(uint32_t d,double rate) {
    AudioStreamBasicDescription format;
    return dopRate(rate) && usbDevice(d) && readU32(d,kAudioDevicePropertyDeviceIsAlive,0) &&
           tySupports(d,rate) && carrierFormat(outputStream(d),rate,&format,0);
}

static bool matches(AudioStreamID stream,AudioObjectPropertySelector selector,
                    const AudioStreamBasicDescription *f) {
    AudioStreamBasicDescription now={0};
    return readValue(stream,selector,&now,sizeof(now)) && sameFormat(&now,f);
}

static bool setFormat(TYAudio *s,AudioObjectPropertySelector selector,AudioStreamBasicDescription *f) {
    AudioStreamID stream=s->dop->stream;
    if (matches(stream,selector,f)) return true;
    if (owner(s->device)!=getpid() || !writeValue(stream,selector,f,sizeof(*f))) return false;
    for (int i=0;i<70;i++) {
        usleep(10000);
        if (matches(stream,selector,f)) return true;
    }
    return false;
}

// The listener touches no audio session pointers: queued notifications from a
// disconnected device cannot access a disposed session. The engine serializes sessions.
static _Atomic(uint64_t) dopEpoch=0;
static OSStatus dopChanged(AudioObjectID object,UInt32 count,const AudioObjectPropertyAddress *props,void *ctx) {
    (void)object;(void)count;(void)props;(void)ctx;
    atomic_fetch_add_explicit(&dopEpoch,1,memory_order_relaxed);
    return noErr;
}

static bool watchDoP(TYDoP *p,AudioObjectID id,AudioObjectPropertyAddress a) {
    if (p->watchCount>=sizeof(p->watches)/sizeof(*p->watches) ||
        AudioObjectAddPropertyListener(id,&a,dopChanged,NULL)!=noErr) return false;
    p->watches[p->watchCount++]=(TYWatch){id,a};
    return true;
}

// Never alter system or DAC volume. An unreadable, muted or attenuated endpoint
// cannot be assumed to preserve the marker and payload (including per-channel gain).
static bool unityGain(AudioDeviceID d,TYDoP *watch) {
    const AudioObjectPropertySelector controls[]={
        kAudioDevicePropertyVolumeScalar,kAudioDevicePropertyVolumeDecibels,
        kAudioDevicePropertyMute,kAudioDevicePropertyProcessMute
    };
    for (UInt32 channel=0;channel<=2;channel++) {
        for (unsigned i=0;i<sizeof(controls)/sizeof(*controls);i++) {
            AudioObjectPropertyAddress a={controls[i],kAudioObjectPropertyScopeOutput,channel};
            if (!AudioObjectHasProperty(d,&a)) continue;
            if (watch && !watchDoP(watch,d,a)) return false;
            union { Float32 gain; UInt32 mute; } v={0};
            UInt32 size=sizeof(v);
            if (AudioObjectGetPropertyData(d,&a,0,NULL,&size,&v)!=noErr || size!=sizeof(v)) return false;
            if (a.mSelector==kAudioDevicePropertyVolumeScalar) {
                if (v.gain!=1.0f) return false;
            } else if (a.mSelector==kAudioDevicePropertyVolumeDecibels) {
                if (v.gain!=0.0f) return false;
            } else if (v.mute) return false;
        }
    }
    return true;
}

static bool sameEndpoint(TYAudio *s) {
    char actual[2048];
    return readU32(s->device,kAudioDevicePropertyDeviceIsAlive,0) &&
           (s->dop->pcm || usbDevice(s->device)) &&
           deviceString(s->device,kAudioDevicePropertyDeviceUID,actual,sizeof(actual)) &&
           !strcmp(s->dop->uid,actual) && outputStream(s->device)==s->dop->stream;
}

static int checkDoP(TYAudio *s) {
    TYDoP *p=s->dop;
    if (!sameEndpoint(s)) return 1;
    if (owner(s->device)!=getpid()) return 2;
    if (!unityGain(s->device,NULL)) return 6;
    if (atomic_load(&s->formatFault) || tyRate(s->device)!=s->rate ||
        !matches(p->stream,kAudioStreamPropertyPhysicalFormat,&p->carrier) ||
        !matches(p->stream,kAudioStreamPropertyVirtualFormat,&p->carrier) ||
        (p->watchCount && atomic_load(&dopEpoch)!=p->epoch)) return 4;
    return 0;
}

static TYStreamFormat describePCM(const AudioStreamBasicDescription *f) {
    if (f->mFormatID!=kAudioFormatLinearPCM || !isfinite(f->mSampleRate) || f->mSampleRate<=0 ||
        !f->mChannelsPerFrame || !f->mBitsPerChannel) return (TYStreamFormat){0};
    return (TYStreamFormat){f->mSampleRate,f->mBitsPerChannel,f->mChannelsPerFrame,
                            (f->mFormatFlags & kAudioFormatFlagIsFloat)!=0};
}

static TYStreamFormat readPCMFormat(AudioStreamID stream,AudioObjectPropertySelector selector) {
    AudioStreamBasicDescription format={0};
    AudioObjectPropertyAddress a=address(selector);
    UInt32 size=sizeof(format);
    if (AudioObjectGetPropertyData(stream,&a,0,NULL,&size,&format)!=noErr || size!=sizeof(format))
        return (TYStreamFormat){0};
    return describePCM(&format);
}

TYOutputInfo tyReadOutput(TYAudio *s) {
    TYOutputInfo info={0};
    if (!s || !s->started || tyCancelled(s) || tyStarved(s) || atomic_load(&s->formatFault)) return info;
    // For both integer PCM and DoP, checkDoP reads both live stream formats
    // and requires an exact match, ownership and unity gain. If it fails,
    // still report the available readings without claiming verification.
    if (s->dop && atomic_load(&s->dop->ready) && checkDoP(s)==0) {
        info.hogKnown=info.exclusive=info.carrierVerified=true;
        info.physical=info.virtualFormat=describePCM(&s->dop->carrier);
        return info;
    }
    pid_t pid=owner(s->device);
    info.exclusive=pid==getpid();
    info.hogKnown=info.exclusive || pid==-1;
    // Don't guess the active stream on multi-stream devices. Either format
    // may be unavailable independently, without affecting audio playback.
    AudioStreamID stream=outputStream(s->device);
    if (!stream) return info;
    info.physical=readPCMFormat(stream,kAudioStreamPropertyPhysicalFormat);
    info.virtualFormat=readPCMFormat(stream,kAudioStreamPropertyVirtualFormat);
    return info;
}

// A rolling checksum detects reordered or changed samples across the ring.
// Producer hashes decoder output. The IOProc independently reads back the
// final host buffer. No locks, allocation, or driver calls on the audio thread.
static inline uint64_t foldSample(uint64_t hash,uint32_t l,uint32_t r) {
    hash=(hash^l)*UINT64_C(1099511628211);
    return (hash^r)*UINT64_C(1099511628211);
}
static void checkpoint(TYAudio *s,const uint16_t *dsd,const int32_t *pcm,uint64_t tail,uint32_t n) {
    TYDoP *p=s->dop;
    uint64_t hash=p->submittedHash;
    for (uint32_t i=0;i<n;i++) {
        hash=pcm ? foldSample(hash,(uint32_t)pcm[2*i],(uint32_t)pcm[2*i+1])
                 : foldSample(hash,dsd[2*i],dsd[2*i+1]);
        if (((tail+i)&255)==255) p->checks[((tail+i)&s->mask)>>8]=hash;
    }
    p->submittedHash=hash;
}
uint32_t tyWriteDoP(TYAudio *s,const uint16_t *src,uint32_t frames) {
    if (!s || !s->dop || !s->dop->words || !src || !frames || tyCancelled(s) || tyStarved(s) ||
        atomic_load(&s->formatFault) || frames>tySpace(s)) return 0;
    uint64_t tail=tySubmitted(s);
    uint32_t i=tail&s->mask;
    uint32_t first=s->capacity-i;
    if (first>frames) first=frames;
    checkpoint(s,src,NULL,tail,frames);
    memcpy(s->dop->words+2*i,src,2*first*sizeof(uint16_t));
    if (frames>first) memcpy(s->dop->words,src+2*first,2*(frames-first)*sizeof(uint16_t));
    atomic_store_explicit(&s->tail,tail+frames,memory_order_release);
    return frames;
}

uint32_t tyWriteInteger(TYAudio *s,const int32_t *src,uint32_t frames) {
    if (!s || !s->dop || !s->dop->integer || !src || !frames || tyCancelled(s) ||
        tyStarved(s) || atomic_load(&s->formatFault) || frames>tySpace(s)) return 0;
    uint64_t tail=tySubmitted(s);
    uint32_t at=tail&s->mask, n=s->capacity-at;
    if (n>frames) n=frames;
    checkpoint(s,NULL,src,tail,frames);
    memcpy(s->dop->integer+2*at,src,8*n);
    if (frames>n) memcpy(s->dop->integer,src+2*n,8*(frames-n));
    atomic_store_explicit(&s->tail,tail+frames,memory_order_release);
    return frames;
}

static void zeroBuffers(AudioBufferList *io) {
    if (io) for (UInt32 i=0;i<io->mNumberBuffers;i++)
        if (io->mBuffers[i].mData) memset(io->mBuffers[i].mData,0,io->mBuffers[i].mDataByteSize);
}

static OSStatus renderDoP(AudioDeviceID d,const AudioTimeStamp *now,
                          const AudioBufferList *input,const AudioTimeStamp *inputTime,
                          AudioBufferList *io,const AudioTimeStamp *outputTime,void *ctx) {
    (void)now;(void)input;(void)inputTime;(void)outputTime;
    TYAudio *s=ctx;
    TYDoP *p=s->dop;
    if (d!=s->device || !io || io->mNumberBuffers!=1 || io->mBuffers[0].mNumberChannels!=2 ||
        !io->mBuffers[0].mData || io->mBuffers[0].mDataByteSize%8 ||
        atomic_load_explicit(&s->formatFault,memory_order_relaxed) ||
        atomic_load_explicit(&dopEpoch,memory_order_relaxed)!=p->epoch) {
        atomic_store(&s->formatFault,true);
        zeroBuffers(io);
        return noErr;
    }
    uint64_t head=atomic_load_explicit(&s->head,memory_order_relaxed);
    uint64_t end=renderEnd(s,head);
    uint64_t initial=head;
    bool send=!tyStarved(s) && atomic_load_explicit(&p->ready,memory_order_acquire) &&
              !tyCancelled(s);
    uint32_t *out=io->mBuffers[0].mData;
    UInt32 frames=io->mBuffers[0].mDataByteSize/8;
    uint32_t preamble=p->preamble>frames?frames:p->preamble;
    uint32_t marker=p->marker;
    for (UInt32 j=0;j<frames;j++) {
        if (p->integer) {
            if (send && head<end) {
                const int32_t *source=p->integer+2*(head&s->mask);
                out[2*j]=(uint32_t)source[0];out[2*j+1]=(uint32_t)source[1];
                ++head;
            } else out[2*j]=out[2*j+1]=0;
            continue;
        }
        // 0x69 is balanced DSD idle. Startup, underrun and normal stop must
        // retain the marker phase, and none of these frames advance position.
        uint32_t left=0x6969, right=0x6969;
        if (p->preamble) p->preamble--;
        else if (send && head<end) {
            const uint16_t *source=p->words+2*(head&s->mask);
            left=source[0];right=source[1];head++;
        }
        out[2*j]=marker|(left<<8);
        out[2*j+1]=marker|(right<<8);
        marker^=0xff000000u;
    }
    if (atomic_load_explicit(&dopEpoch,memory_order_relaxed)!=p->epoch) {
        atomic_store(&s->formatFault,true);
        zeroBuffers(io);
        return noErr;
    }
    if (head>initial) {
        uint64_t hash=p->renderedHash, checked=0;
        bool ok=true;
        const uint32_t *payload=out+2*preamble;
        for (uint64_t pos=initial;pos<head;pos++,payload+=2) {
            uint32_t l=payload[0],r=payload[1];
            if (!p->integer) {
                uint32_t tag=p->marker^(((pos-initial+preamble)&1)?0xff000000u:0);
                ok=ok && (l&0xff0000ff)==tag && (r&0xff0000ff)==tag;
                l=(l>>8)&65535; r=(r>>8)&65535;
            }
            hash=foldSample(hash,l,r);
            if ((pos&255)==255) {
                ok=ok && hash==p->checks[(pos&s->mask)>>8];
                checked=pos+1;
            }
        }
        p->renderedHash=hash;
        if (atomic_load(&s->sealed) && head==tySubmitted(s)) {
            ok=ok && hash==p->submittedHash;
            checked=head;
        }
        if (!ok) {
            atomic_store(&s->mismatch,true);
            atomic_store(&s->formatFault,true);
            zeroBuffers(io);
            return noErr;
        }
        if (checked) atomic_store(&s->verified,checked);
    }
    if (send) underrun(s,(uint32_t)(head-initial),frames-preamble);
    p->marker=marker;
    if (head!=initial) atomic_store_explicit(&s->head,head,memory_order_release);
    return noErr;
}

static int startDoP(TYAudio *s) {
    TYDoP *p=s->dop;
    AudioDeviceID d=s->device;
    if (s->started || p->watchCount) return 3;
    if (readU32(d,kAudioDevicePropertyDeviceIsRunningSomewhere,1)) return 2;
    p->epoch=atomic_load(&dopEpoch);
    if (!watchDoP(p,d,address(kAudioDevicePropertyNominalSampleRate)) ||
        !watchDoP(p,d,address(kAudioDevicePropertyHogMode)) ||
        !watchDoP(p,d,address(kAudioDevicePropertyDeviceIsAlive)) ||
        !watchDoP(p,p->stream,address(kAudioStreamPropertyPhysicalFormat)) ||
        !watchDoP(p,p->stream,address(kAudioStreamPropertyVirtualFormat))) return 4;
    if (!unityGain(d,p)) return 6;
    int result=checkDoP(s);
    if (result || tyCancelled(s)) return result?result:1;
    if (AudioDeviceStart(d,p->proc)!=noErr) return 3;
    s->started=true;
    result=checkDoP(s);
    if (result || tyCancelled(s)) return result?result:1;
    atomic_store_explicit(&p->ready,true,memory_order_release);
    return 0;
}

static void closeDoP(TYAudio *s) {
    TYDoP *p=s->dop;
    if (p->proc) {
        if (s->started) {
            // tyCancel already requests DSD idle. Give it a bounded runway
            // before stopping the stream, even for an explicit pause/seek.
            if (!atomic_load(&s->formatFault)) usleep(25000);
            AudioDeviceStop(s->device,p->proc);
        }
        AudioDeviceDestroyIOProcID(s->device,p->proc);
        p->proc=NULL;
    }
    while (p->watchCount) {
        TYWatch *w=&p->watches[--p->watchCount];
        AudioObjectRemovePropertyListener(w->object,&w->property,dopChanged,NULL);
    }
    if (s->hog && owner(s->device)==getpid()) {
        if (s->needRestore && sameEndpoint(s)) {
            // Some drivers will not accept a simultaneous change of the
            // nominal rate and the physical encoding. Retry separately.
            bool physical=setFormat(s,kAudioStreamPropertyPhysicalFormat,&p->physical);
            if (owner(s->device)==getpid() && tyRate(s->device)!=s->oldRate) {
                switchRate(s->device,s->oldRate);
                physical=false;
            }
            if (!physical) setFormat(s,kAudioStreamPropertyPhysicalFormat,&p->physical);
            setFormat(s,kAudioStreamPropertyVirtualFormat,&p->virtualFormat);
        }
        moveHog(s->device,false);
    }
    s->hog=false;
    s->started=false;
}

static void planBuffer(TYAudio *s) {
    // Power-of-two SPSC ring, capped at 16 MiB for network sources. At
    // DSD256 this holds ~5.94 seconds, without unpacking a whole track.
    const double maxFrames=s->network?(s->dop && !s->dop->pcm?4194304.:2097152.):1048576.;
    uint32_t target=(uint32_t)fmin(s->rate*(s->network?8.:5.),maxFrames);
    if (s->bufferSeconds>0 && s->bufferMiB>=1) {
        uint32_t bytes=s->dop && !s->dop->pcm?4:8;
        uint32_t cap=65536;
        while (cap*2 <= (s->bufferMiB*1048576u)/bytes) cap*=2;
        target=(uint32_t)fmin(s->rate*s->bufferSeconds,cap);
    }
    atomic_store(&s->transport,readU32(s->device,kAudioDevicePropertyTransportType,0));
    AudioStreamBasicDescription physical={0};
    AudioStreamID stream=outputStream(s->device);
    if (stream && readValue(stream,kAudioStreamPropertyPhysicalFormat,&physical,sizeof(physical)))
        atomic_store(&s->bits,physical.mBitsPerChannel);
    s->capacity=65536;
    while (s->capacity<target) s->capacity*=2;
    s->mask=s->capacity-1;
    UInt32 lag=readU32(s->device,kAudioDevicePropertyBufferFrameSize,512)*2;
    AudioObjectPropertyAddress pa={kAudioDevicePropertyLatency,kAudioObjectPropertyScopeOutput,kAudioObjectPropertyElementMain};
    UInt32 ioLatency=0,bytes=sizeof(ioLatency);
    if (!AudioObjectGetPropertyData(s->device,&pa,0,NULL,&bytes,&ioLatency)) lag+=ioLatency;
    s->tailMS=(uint32_t)fmin(500.,fmax(45.,12.+ceil(1000.*lag/s->rate)));
}

static int openCarrier(TYAudio *s,uint32_t d,const char *uid,double rate,uint32_t bits) {
    if (!s || !uid || !*uid || tyCancelled(s) || s->dop || s->au) return 1;
    if (!bits && !usbDevice(d)) return 5;
    if ((!bits && !dopRate(rate)) || !(rate>=8000 && rate<=1536000) || !tySupports(d,rate)) return 4;
    TYDoP *p=calloc(1,sizeof(*p));
    if (!p) return 3;
    s->dop=p;
    p->pcm=bits!=0;
    s->device=d;
    s->rate=rate;
    p->stream=outputStream(d);
    atomic_init(&p->ready,false);
    if (!p->stream || strlcpy(p->uid,uid,sizeof(p->uid))>=sizeof(p->uid) || !sameEndpoint(s)) return 1;
    if (!carrierFormat(p->stream,rate,&p->carrier,bits)) return 4;
    if (owner(d)!=-1 || readU32(d,kAudioDevicePropertyDeviceIsRunningSomewhere,1)) return 2;
    if (!unityGain(d,NULL)) return 6;
    moveHog(d,true);
    if (owner(d)!=getpid()) return 2;
    s->hog=true;
    if (tyCancelled(s) || !sameEndpoint(s)) return 1;
    if (readU32(d,kAudioDevicePropertyDeviceIsRunningSomewhere,1)) return 2;
    s->oldRate=tyRate(d);
    if (!(s->oldRate>=8000 && s->oldRate<=1536000) ||
        !readValue(p->stream,kAudioStreamPropertyPhysicalFormat,&p->physical,sizeof(p->physical)) ||
        !readValue(p->stream,kAudioStreamPropertyVirtualFormat,&p->virtualFormat,sizeof(p->virtualFormat)) ||
        p->physical.mSampleRate!=s->oldRate || p->virtualFormat.mSampleRate!=s->oldRate) return 4;
    s->needRestore=true;
    if (!switchRate(d,rate)) return 4;
    if (tyCancelled(s) || !sameEndpoint(s)) return 1;
    if (!setFormat(s,kAudioStreamPropertyPhysicalFormat,&p->carrier) ||
        !setFormat(s,kAudioStreamPropertyVirtualFormat,&p->carrier)) return 4;
    if (tyCancelled(s)) return 1;
    int check=checkDoP(s);
    if (check) return check;
    planBuffer(s);
    p->checks=calloc(s->capacity>>8,sizeof(uint64_t));
    if (!p->checks) return 3;
    if (bits) {
        p->integer=calloc((size_t)2*s->capacity,sizeof(*p->integer));
        if (!p->integer) return 3;
    } else {
        p->words=calloc((size_t)2*s->capacity,sizeof(*p->words));
        if (!p->words) return 3;
        p->preamble=(uint32_t)(rate/10);
        p->marker=0x05000000u;
    }
    if (AudioDeviceCreateIOProcID(d,renderDoP,s,&p->proc)!=noErr || !p->proc) return 3;
    return checkDoP(s);
}

int tyOpenDoP(TYAudio *s,uint32_t d,const char *uid,double rate) {
    return openCarrier(s,d,uid,rate,0);
}
int tyOpenInteger(TYAudio *s,uint32_t d,const char *uid,double rate,uint32_t bits) {
    if (bits!=16 && bits!=24 && bits!=32) return 4;
    return openCarrier(s,d,uid,rate,bits);
}

void tyClose(TYAudio *s) {
    // Only explicit stops of a running float stream need a final render.
    // Wait on the device queue, never the main thread or audio callback.
    // A disconnected driver may never call back, so bound the wait.
    TYStopState stop=atomic_load(&s->stop);
    if (s->au && s->started && (stop==TYStopRequested || stop==TYPauseRequested)) {
        uint32_t budget=stop==TYPauseRequested ? 160 : (s->tailMS<80?s->tailMS:80);
        while (budget-- && atomic_load(&s->stop)==stop &&
               !atomic_load(&s->formatFault) && !tyStarved(s)) usleep(1000);
    }
    atomic_store(&s->stop,TYSilent);
    if (s->dop) {closeDoP(s);return;}
    if(s->au){
        if(s->started) AudioOutputUnitStop(s->au);
        AudioUnitUninitialize(s->au);
        AudioComponentInstanceDispose(s->au);s->au=NULL;
    }
    if(s->hog && owner(s->device)==getpid()) {
        if(s->needRestore) switchRate(s->device,s->oldRate);
        moveHog(s->device,false);
    }
    s->hog=false;s->started=false;
}
void tyDestroy(TYAudio *s) {
    if(!s)return;
    tyClose(s);
    if (s->dop) {free(s->dop->checks);free(s->dop->words);free(s->dop->integer);free(s->dop);}
    free(s->ring);free(s);
}
int tyConfigure(TYAudio *s,uint32_t d,const char *uid,double requested,bool exclusive,bool match) {
    char actual[2048];
    if(s->dop || tyCancelled(s)|| !deviceString(d,kAudioDevicePropertyDeviceUID,actual,sizeof(actual)) ||
       strcmp(uid,actual)!=0 || !readU32(d,kAudioDevicePropertyDeviceIsAlive,0))return 1;
    s->device=d;
    s->oldRate=tyRate(d);
    if(!(s->oldRate>=8000 && s->oldRate<=1536000))return 1;
    if(exclusive){
        if(owner(d)!=-1)return 2;
        moveHog(d,true);
        if(owner(d)!=getpid())return 2;
        s->hog=true;
        if(match && requested>=8000 && fabs(s->oldRate-requested)>.1 && tySupports(d,requested)){
            s->needRestore=true;
            if(!switchRate(d,requested))return 4;
        }
    }
    if(tyCancelled(s))return 1;
    s->rate=tyRate(d);
    if(!(s->rate>=8000 && s->rate<=1536000))return 4;
    AudioComponentDescription desc={.componentType=kAudioUnitType_Output,.componentSubType=kAudioUnitSubType_HALOutput,.componentManufacturer=kAudioUnitManufacturer_Apple};
    AudioComponent a=AudioComponentFindNext(NULL,&desc);
    if(!a || AudioComponentInstanceNew(a,&s->au)!=noErr)return 3;
    if(AudioUnitSetProperty(s->au,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&d,sizeof(d))!=noErr)return 3;
    AudioStreamBasicDescription pcm={.mSampleRate=s->rate,.mFormatID=kAudioFormatLinearPCM,.mFormatFlags=kAudioFormatFlagsNativeFloatPacked|kAudioFormatFlagIsNonInterleaved,
        .mBytesPerPacket=4,.mFramesPerPacket=1,.mBytesPerFrame=4,.mChannelsPerFrame=2,.mBitsPerChannel=32};
    if(AudioUnitSetProperty(s->au,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Input,0,&pcm,sizeof(pcm))!=noErr)return 4;
    AURenderCallbackStruct cb={render,s};
    if(AudioUnitSetProperty(s->au,kAudioUnitProperty_SetRenderCallback,kAudioUnitScope_Input,0,&cb,sizeof(cb))!=noErr)return 3;
    if(AudioUnitInitialize(s->au)!=noErr)return 3;
    planBuffer(s);
    s->ring=calloc((size_t)2*s->capacity,sizeof(float));
    if(!s->ring)return 3;
    return 0;
}
double tyOutputRate(TYAudio *s){return s->rate;}
int tyHealth(TYAudio *s) {
    if (tyMismatch(s)) return 8;
    if (tyStarved(s)) return 7;
    if (s->dop) {
        if (!s->dop->proc) return 1;
        int rc=checkDoP(s);
        if (rc) atomic_store(&s->formatFault,true);
        return rc;
    }
    if(!s->au || !readU32(s->device,kAudioDevicePropertyDeviceIsAlive,0))return 1;
    if(s->hog && owner(s->device)!=getpid())return 2;
    UInt32 size=sizeof(AudioDeviceID);AudioDeviceID actual=0;
    if(AudioUnitGetProperty(s->au,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&actual,&size)!=noErr || actual!=s->device)return 1;
    if(atomic_load(&s->formatFault) || fabs(tyRate(s->device)-s->rate)>.1)return 4;
    return 0;
}
int tyBegin(TYAudio *s) {
    if(tyCancelled(s))return 1;
    int check=tyHealth(s);if(check)return check;
    if (s->dop) return startDoP(s);
    // The session clock runs through gapless joins, so only a new stream
    // (including a seek or resume) starts at zero.
    s->fadeFrames=(uint32_t)llround(s->rate*0.005);
    // Use the same device buffer/latency estimate as natural end-of-track.
    // Cap it so a slow route cannot indefinitely hold up a quick resume.
    s->pauseDrainLeft=(uint32_t)ceil(s->rate*fmin(100.,s->tailMS)/1000.);
    s->smooth=atomic_load(&s->gain);
    if(AudioOutputUnitStart(s->au)!=noErr)return 3;
    s->started=true;return 0;
}
struct TYPCM { ExtAudioFileRef file; UInt32 channels; SInt64 expected; };
static TYPCM *openFile(const char *path,double outputRate,double absOffset,UInt32 bits){
    if(!path || !isfinite(absOffset) || absOffset<0 || !isfinite(outputRate))return NULL;
    TYPCM *src=calloc(1,sizeof(*src));
    if(!src)return NULL;
    CFURLRef url=CFURLCreateFromFileSystemRepresentation(NULL,(const UInt8*)path,strlen(path),false);
    if(!url){free(src);return NULL;}
    OSStatus rc=ExtAudioFileOpenURL(url,&src->file);CFRelease(url);
    if(rc!=noErr)goto fail;
    AudioStreamBasicDescription asbd;UInt32 size=sizeof(asbd);
    if(ExtAudioFileGetProperty(src->file,kExtAudioFileProperty_FileDataFormat,&size,&asbd)!=noErr)goto fail;
    if(!(asbd.mSampleRate>0 && asbd.mSampleRate<=1536000) || absOffset*asbd.mSampleRate>=(double)INT64_MAX*0.5)goto fail;
    UInt32 ch=asbd.mChannelsPerFrame;
    if(ch!=1 && ch!=2)goto fail;
    if (bits) {
        if (ch!=2 || asbd.mSampleRate!=outputRate) goto fail;
        if (asbd.mFormatID==kAudioFormatLinearPCM) {
            if ((asbd.mFormatFlags&kAudioFormatFlagIsFloat) ||
                !(asbd.mFormatFlags&kAudioFormatFlagIsSignedInteger) || bits!=asbd.mBitsPerChannel) goto fail;
        } else {
            if (asbd.mFormatID!=kAudioFormatFLAC && asbd.mFormatID!=kAudioFormatAppleLossless) goto fail;
            AudioFileID file=NULL; SInt32 depth=0; size=sizeof(file);
            if (ExtAudioFileGetProperty(src->file,kExtAudioFileProperty_AudioFile,&size,&file) || !file) goto fail;
            size=sizeof(depth);
            if (AudioFileGetProperty(file,kAudioFilePropertySourceBitDepth,&size,&depth) || depth!=(SInt32)bits) goto fail;
        }
    }
    src->channels=ch;
    // An interrupted SMB read may report success with zero frames. Check
    // exact lengths only for formats that do not have codec padding or SRC.
    if ((bits || tyVolumePath(path)) && asbd.mSampleRate==outputRate &&
        (asbd.mFormatID==kAudioFormatLinearPCM || asbd.mFormatID==kAudioFormatFLAC ||
         asbd.mFormatID==kAudioFormatAppleLossless)) {
        SInt64 length=0;UInt32 bytes=sizeof(length);
        if (ExtAudioFileGetProperty(src->file,kExtAudioFileProperty_FileLengthFrames,&bytes,&length)==noErr
            && length>0) src->expected=length-llround(absOffset*asbd.mSampleRate);
    }
    AudioStreamBasicDescription client={.mSampleRate=outputRate,.mFormatID=kAudioFormatLinearPCM,.mFormatFlags=kAudioFormatFlagsNativeFloatPacked,
        .mBitsPerChannel=32,.mChannelsPerFrame=ch,.mBytesPerFrame=ch*4,.mFramesPerPacket=1,.mBytesPerPacket=ch*4};
    if(bits) client.mFormatFlags=kAudioFormatFlagIsSignedInteger | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    if(ExtAudioFileSetProperty(src->file,kExtAudioFileProperty_ClientDataFormat,sizeof(client),&client)!=noErr)goto fail;
    if(absOffset>0 && ExtAudioFileSeek(src->file,llround(absOffset*asbd.mSampleRate))!=noErr)goto fail;
    return src;
fail:
    tyReadClose(src);return NULL;
}
TYPCM *tyReadOpen(const char *path,double outputRate,double absOffset){
    return openFile(path,outputRate,absOffset,0);
}
TYPCM *tyReadOpenInteger(const char *path,double rate,double offset,uint32_t bits) {
    if (bits!=16 && bits!=24 && bits!=32) return NULL;
    return openFile(path,rate,offset,bits);
}
int tyReadInteger(TYPCM *d,int32_t *buf,uint32_t count) {
    AudioBufferList io={.mNumberBuffers=1,.mBuffers={{2,count*8,buf}}};
    UInt32 n=count;
    if (ExtAudioFileRead(d->file,&n,&io)!=noErr || n>count || (!n && d->expected>0)) return -1;
    if (d->expected>0) d->expected-=n;
    return (int)n;
}
int tyRead(TYPCM *d,float *buf,uint32_t count){
    AudioBufferList io={.mNumberBuffers=1,.mBuffers={{d->channels,count*d->channels*4,buf}}};
    UInt32 n=count;
    if(ExtAudioFileRead(d->file,&n,&io)!=noErr || n>count)return -1;
    if(!n && d->expected>0)return -1;
    if(d->expected>0)d->expected-=n;
    if(d->channels==1)
        for(UInt32 i=n;i>0;i--) buf[2*i-1]=buf[2*i-2]=buf[i-1];
    return (int)n;
}
void tyReadClose(TYPCM *d){
    if(!d)return;
    if(d->file)ExtAudioFileDispose(d->file);
    free(d);
}
