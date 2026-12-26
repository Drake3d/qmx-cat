#pragma once
#import <Cocoa/Cocoa.h>

@interface MainWindowController : NSWindowController
- (void)shutdown;  // releases the radio (unkeys TX) and audio
@end
