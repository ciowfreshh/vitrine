#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>

// The player calls these off the render thread, with its output graph locked.
void SGAutoMixProbeConnection(AudioUnit unit, const AudioUnitConnection *connection);
void SGAutoMixProbeForget(AudioUnit unit);
NSDictionary *SGAutoMixProbeInspect(AudioUnit mixer);
void SGAutoMixProbeStop(void);

void SGAutoMixTestStart(void);
NSString *SGAutoMixTestEnd(void);
