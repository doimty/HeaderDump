#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>

// Registration only: never invokes target metadata code or messages UIKit.
// Call before UIApplication posts its launch notifications (the constructor).
void HDObserveInjectionLaunch(BOOL application);
// The task always runs on a serial background queue, after a lifecycle event
// reaches the main queue and the outermost main run loop becomes idle. Extensions
// need only that idle boundary. Nested startup run loops cannot open the gate.
void HDAfterInjectionLaunch(dispatch_block_t task);
// Creates a suspended timer. On expiry, reportTimeout may attempt a failure
// marker; an independent queue exits 124 after one second even if reporting or
// an already-running finalizer is stuck. Caller sets the timer and resumes it.
dispatch_source_t HDCreateInjectionWatchdog(dispatch_queue_t queue, dispatch_block_t reportTimeout);
