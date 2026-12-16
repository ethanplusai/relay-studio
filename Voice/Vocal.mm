#import "Vocal.h"
#include "VocalRack.hpp"
#include <memory>

static void configure(VocalRack &r, VocalSettings s) {
  auto &c = r.controls;
  c.mask = s.mask;
  c.amount = s.amount;
  c.speed = s.speed;
  c.shift = s.shift;
  c.human = s.human;
  c.gate = s.gate;
  c.squeeze = s.squeeze;
  c.air = s.air;
  c.deess = s.deess;
  c.space = s.space;
  c.blend = s.blend;
}
void renderVocal(float *data, int count, float rate, VocalSettings settings) {
  auto rack = std::make_unique<VocalRack>(rate);
  configure(*rack, settings);
  for (int i = 0; i < count + rack->latency; i++) {
    float y = rack->tick(i < count ? data[i] : 0);
    if (i >= rack->latency)
      data[i - rack->latency] = y;
  }
}
struct Take {
  std::unique_ptr<VocalRack> rack;
  std::unique_ptr<float[]> audio;
  std::atomic<float> monitor{0}, peak{0};
  std::atomic<int> written{0}, clipped{0};
  std::atomic<bool> armed{false};
  std::atomic<int64_t> elapsed{0};
  int limit = 0, pre = 0;
  double interval = 0;
  bool click = false;
  float volume = 0;
  void process(float *data, int n) {
    float block = 0;
    bool capture = armed.load();
    int64_t t = elapsed.load();
    int index = written.load();
    for (int i = 0; i < n; i++) {
      float x = data[i];
      block = std::max(block, std::abs(x));
      float tick = 0;
      if (capture && index < limit) {
        if (t >= 0) {
          audio[index++] = x;
          if (std::abs(x) >= .999f)
            clipped.fetch_add(1, std::memory_order_relaxed);
        }
        if (t < 0 || click) {
          double beat = (t + pre) / interval;
          int step = int(beat);
          double sec = (beat - step) * interval / rack->rate;
          if (sec < .035)
            tick = .16f * sin((step % 4 ? 6500 : 9500) * sec) * exp(-150 * sec);
        }
        t++;
      }
      volume += (monitor.load(std::memory_order_relaxed) - volume) *
                (350 / rack->rate);
      data[i] = std::clamp(rack->tick(x) * volume + tick, -.9f, .9f);
    }
    peak = std::max(block, peak.load() * float(exp(-12 * n / rack->rate)));
    if (capture) {
      elapsed = t;
      written = index;
    }
  }
};
@interface TempuInput : AUAudioUnit {
@public
  Take take;
  AUAudioUnitBusArray *inputs, *outputs;
}
@end
@implementation TempuInput
- (instancetype)initWithComponentDescription:(AudioComponentDescription)d
                                     options:
                                         (AudioComponentInstantiationOptions)o
                                       error:(NSError **)error {
  self = [super initWithComponentDescription:d options:o error:error];
  if (self) {
    AVAudioFormat *f =
        [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000
                                                       channels:1];
    AUAudioUnitBus *in = [[AUAudioUnitBus alloc] initWithFormat:f error:error];
    AUAudioUnitBus *out = [[AUAudioUnitBus alloc] initWithFormat:f error:error];
    if (!in || !out)
      return nil;
    inputs =
        [[AUAudioUnitBusArray alloc] initWithAudioUnit:self
                                               busType:AUAudioUnitBusTypeInput
                                                busses:@[ in ]];
    outputs =
        [[AUAudioUnitBusArray alloc] initWithAudioUnit:self
                                               busType:AUAudioUnitBusTypeOutput
                                                busses:@[ out ]];
  }
  return self;
}
- (AUAudioUnitBusArray *)inputBusses {
  return inputs;
}
- (AUAudioUnitBusArray *)outputBusses {
  return outputs;
}
- (BOOL)allocateRenderResourcesAndReturnError:(NSError **)error {
  AVAudioFormat *f = outputs[0].format;
  if (f.channelCount != 1 || f.commonFormat != AVAudioPCMFormatFloat32 ||
      f.sampleRate < 16000 || f.sampleRate > 192000 ||
      ![inputs[0].format isEqual:f])
    return NO;
  if (!take.rack || take.rack->rate != f.sampleRate)
    take.rack = std::make_unique<VocalRack>(f.sampleRate);
  return [super allocateRenderResourcesAndReturnError:error];
}
- (AUInternalRenderBlock)internalRenderBlock {
  Take *state = &take;
  return ^AUAudioUnitStatus(
      AudioUnitRenderActionFlags *flags, const AudioTimeStamp *ts,
      AVAudioFrameCount count, NSInteger bus, AudioBufferList *out,
      const AURenderEvent *events, AURenderPullInputBlock pull) {
    if (!pull)
      return kAudioUnitErr_NoConnection;
    AUAudioUnitStatus status = pull(flags, ts, count, 0, out);
    if (status != noErr)
      return status;
    if (!out->mBuffers[0].mData || !state->rack)
      return kAudioUnitErr_Uninitialized;
    state->process((float *)out->mBuffers[0].mData, count);
    *flags &= ~kAudioUnitRenderAction_OutputIsSilence;
    return noErr;
  };
}
@end
AudioComponentDescription vocalDescription(void) {
  return {kAudioUnitType_Effect, 'Tvox', 'Tmpu', 0, 0};
}
void registerVocal(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    [AUAudioUnit registerSubclass:TempuInput.class
           asComponentDescription:vocalDescription()
                             name:@"TEMPU: Live Voice"
                          version:1];
  });
}
static Take &takeFor(AUAudioUnit *unit) { return ((TempuInput *)unit)->take; }
void setVocal(AUAudioUnit *unit, VocalSettings settings, float monitor) {
  auto &t = takeFor(unit);
  if (t.rack)
    configure(*t.rack, settings);
  t.monitor = monitor;
}
bool armVocal(AUAudioUnit *unit, double lead, double bpm, bool click,
              double seconds) {
  auto &t = takeFor(unit);
  if (!t.rack || t.armed)
    return false;
  float rate = t.rack->rate;
  t.limit = int(round(rate * seconds));
  t.audio.reset(new (std::nothrow) float[t.limit]);
  if (!t.audio)
    return false;
  t.pre = round(lead * rate);
  t.interval = rate * 60 / bpm;
  t.click = click;
  t.elapsed = -t.pre;
  t.armed = true;
  return true;
}
TakeMeter vocalMeter(AUAudioUnit *unit) {
  auto &t = takeFor(unit);
  if (!t.rack)
    return {};
  return {t.peak,
          t.rack->detected,
          t.rack->target,
          t.written,
          t.limit,
          t.clipped,
          double(t.elapsed) / t.rack->rate};
}
const float *vocalSamples(AUAudioUnit *unit) {
  return takeFor(unit).audio.get();
}
