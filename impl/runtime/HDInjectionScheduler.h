#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>

// Registration only: never invokes target metadata code or messages UIKit.
// Call before UIApplication posts its launch notifications (the constructor).
void HDObserveInjectionLaunch(BOOL application);
// The task always runs on a serial background queue, after a lifecycle event
// reaches the main queue and the outermost main run loop becomes idle. Extensions
// need only that idle boundary. Nested startup run loops cannot open the gate.
void HDAfterInjectionLaunch(dispatch_block_t task);
// Creates a suspended timer. Expiry claims the terminal record; a committed
// completion makes a late timer inert. A won timeout reports then exits 124.
// An independent queue exits after one second if claiming/reporting is stuck,
// without making filesystem calls of its own. Caller sets/resumes the timer.
dispatch_source_t HDCreateInjectionWatchdog(dispatch_queue_t queue, BOOL (^claimTimeout)(void), dispatch_block_t reportTimeout);
