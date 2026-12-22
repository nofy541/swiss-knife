#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Kills every process whose BSD short name matches `name` (for example
/// "SpringBoard", "cfprefsd", "fontservicesd"). Uses sysctl + kill(2), so it
/// works after Dopamine root elevation even when no jailbreak bootstrap
/// (killall/sbreload) is installed.
FOUNDATION_EXPORT BOOL SKKillProcessNamed(NSString *name, int signal);

NS_ASSUME_NONNULL_END
