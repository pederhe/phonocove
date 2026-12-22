#include "../../Sources/Audio/Audio.h"
// The test binary links no real audio implementation. All transport state is
// held in this process. Only one mock session runs at a time.
typedef struct {
    int network, stamps;
    bool retryWaiting;
    int created, destroyed, opened, started, closed, cancelled, paused;
    uint64_t pauseLimit;
    int pcmConfigs, pcmReaders, pcmWrites, rejectedSamples, gains;
    uint64_t frames, played;
    double rate, failureToCloseSeconds;
} Stats;
void fakeReset(uint64_t firstFrame, int openError, int beginError, bool stall, bool failWrite);
void fakeAdvance(uint64_t frames);
void fakePeriod(uint64_t len);
// Hold the first retry until the test observes it and acts, or cancels playback.
void fakeNetwork(int lostStamps, int brokenReads, bool replace);
void fakeAllowRetry(void);
void fakeStarve(void);
void fakeDisconnect(void);
Stats fakeStats(void);
