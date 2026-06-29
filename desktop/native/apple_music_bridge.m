#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>

static void DebugLog(NSString *message) {
  if (!getenv("MINERADIO_APPLE_BRIDGE_DEBUG")) return;
  fprintf(stderr, "[AppleMusicBridge] %s\n", message.UTF8String);
  fflush(stderr);
}

static NSString *StringAttribute(AXUIElementRef element, CFStringRef attribute) {
  CFTypeRef value = NULL;
  if (AXUIElementCopyAttributeValue(element, attribute, &value) != kAXErrorSuccess || !value) return nil;
  NSString *result = nil;
  if (CFGetTypeID(value) == CFStringGetTypeID()) result = [(__bridge NSString *)value copy];
  CFRelease(value);
  return result;
}

static NSArray *Children(AXUIElementRef element) {
  CFTypeRef value = NULL;
  if (AXUIElementCopyAttributeValue(element, kAXChildrenAttribute, &value) != kAXErrorSuccess || !value) return @[];
  NSArray *result = @[];
  if (CFGetTypeID(value) == CFArrayGetTypeID()) result = [(__bridge NSArray *)value copy];
  CFRelease(value);
  return result;
}

static AXUIElementRef FindElement(AXUIElementRef root, BOOL (^matches)(AXUIElementRef), NSInteger depth) {
  if (!root || depth > 24) return NULL;
  if (matches(root)) return (AXUIElementRef)CFRetain(root);
  for (id childValue in Children(root)) {
    AXUIElementRef child = (__bridge AXUIElementRef)childValue;
    AXUIElementRef found = FindElement(child, matches, depth + 1);
    if (found) return found;
  }
  return NULL;
}

static AXUIElementRef FirstWindow(AXUIElementRef appElement) {
  CFTypeRef focused = NULL;
  if (AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute, &focused) == kAXErrorSuccess && focused) {
    return (AXUIElementRef)focused;
  }
  CFTypeRef windowsValue = NULL;
  if (AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute, &windowsValue) != kAXErrorSuccess || !windowsValue) {
    return NULL;
  }
  NSArray *windows = (__bridge NSArray *)windowsValue;
  AXUIElementRef window = windows.count ? (AXUIElementRef)CFRetain((__bridge AXUIElementRef)windows[0]) : NULL;
  CFRelease(windowsValue);
  return window;
}

static BOOL SetTextValue(AXUIElementRef element, NSString *value) {
  return AXUIElementSetAttributeValue(element, kAXValueAttribute, (__bridge CFTypeRef)value) == kAXErrorSuccess;
}

static BOOL ElementCenter(AXUIElementRef element, CGPoint *point) {
  CFTypeRef positionValue = NULL;
  CFTypeRef sizeValue = NULL;
  if (AXUIElementCopyAttributeValue(element, kAXPositionAttribute, &positionValue) != kAXErrorSuccess || !positionValue) {
    return NO;
  }
  if (AXUIElementCopyAttributeValue(element, kAXSizeAttribute, &sizeValue) != kAXErrorSuccess || !sizeValue) {
    CFRelease(positionValue);
    return NO;
  }
  CGPoint position = CGPointZero;
  CGSize size = CGSizeZero;
  BOOL ok = AXValueGetValue(positionValue, kAXValueCGPointType, &position)
    && AXValueGetValue(sizeValue, kAXValueCGSizeType, &size);
  CFRelease(positionValue);
  CFRelease(sizeValue);
  if (!ok) return NO;
  *point = CGPointMake(position.x + size.width * 0.5, position.y + size.height * 0.5);
  return YES;
}

static void Click(CGPoint point, NSInteger clickCount) {
  for (int click = 1; click <= clickCount; click++) {
    CGEventRef down = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, point, kCGMouseButtonLeft);
    CGEventRef up = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseUp, point, kCGMouseButtonLeft);
    CGEventSetIntegerValueField(down, kCGMouseEventClickState, click);
    CGEventSetIntegerValueField(up, kCGMouseEventClickState, click);
    CGEventPost(kCGHIDEventTap, down);
    CGEventPost(kCGHIDEventTap, up);
    CFRelease(down);
    CFRelease(up);
    usleep(75000);
  }
}

static void PrintJSON(NSDictionary *payload) {
  NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
  fwrite(data.bytes, 1, data.length, stdout);
  fputc('\n', stdout);
}

static BOOL AccessibilityTrusted(BOOL prompt) {
  NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @(prompt)};
  return AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
}

static NSRunningApplication *MusicApplication(void) {
  NSArray *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.Music"];
  if (apps.count) return apps[0];
  NSURL *url = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:@"com.apple.Music"];
  if (!url) return nil;
  __block NSRunningApplication *launchedApp = nil;
  dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
  NSWorkspaceOpenConfiguration *configuration = [NSWorkspaceOpenConfiguration configuration];
  configuration.activates = YES;
  [[NSWorkspace sharedWorkspace] openApplicationAtURL:url
    configuration:configuration
    completionHandler:^(NSRunningApplication *app, NSError *error) {
      if (!error) launchedApp = app;
      dispatch_semaphore_signal(semaphore);
    }];
  dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
  return launchedApp;
}

static NSString *MusicAccountName(void) {
  NSArray *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.Music"];
  if (!apps.count || !AccessibilityTrusted(NO)) return @"";
  NSRunningApplication *music = apps[0];
  AXUIElementRef appElement = AXUIElementCreateApplication(music.processIdentifier);
  AXUIElementRef window = FirstWindow(appElement);
  AXUIElementRef accountButton = FindElement(window, ^BOOL(AXUIElementRef candidate) {
    return [StringAttribute(candidate, kAXIdentifierAttribute) isEqualToString:@"Music.accountButton"];
  }, 0);
  NSString *name = accountButton
    ? (StringAttribute(accountButton, kAXDescriptionAttribute) ?: StringAttribute(accountButton, kAXTitleAttribute))
    : @"";
  if (accountButton) CFRelease(accountButton);
  if (window) CFRelease(window);
  CFRelease(appElement);
  return name ?: @"";
}

static BOOL ClickAlbumTrack(AXUIElementRef appElement, NSString *albumTrackNeedle, NSInteger attempts) {
  for (NSInteger attempt = 0; attempt < attempts; attempt++) {
    AXUIElementRef window = FirstWindow(appElement);
    AXUIElementRef element = FindElement(window, ^BOOL(AXUIElementRef candidate) {
      NSString *identifier = StringAttribute(candidate, kAXIdentifierAttribute);
      return [identifier containsString:@"AlbumTrackLockup"]
        && [identifier containsString:albumTrackNeedle];
    }, 0);
    if (window) CFRelease(window);
    if (element) {
      CGPoint point = CGPointZero;
      BOOL hasPoint = ElementCenter(element, &point);
      CFRelease(element);
      if (!hasPoint) return NO;
      Click(point, 2);
      return YES;
    }
    usleep(100000);
  }
  return NO;
}

static int PlayTrack(NSString *trackID, NSString *query) {
  DebugLog(@"checking accessibility");
  if (!AccessibilityTrusted(YES)) {
    PrintJSON(@{@"ok": @NO, @"error": @"ACCESSIBILITY_REQUIRED"});
    return 10;
  }

  NSRunningApplication *music = MusicApplication();
  if (!music) {
    PrintJSON(@{@"ok": @NO, @"error": @"MUSIC_APP_NOT_FOUND"});
    return 11;
  }
  DebugLog(@"activating Music");
  [music unhide];
  [music activateWithOptions:NSApplicationActivateIgnoringOtherApps];
  usleep(650000);

  AXUIElementRef appElement = AXUIElementCreateApplication(music.processIdentifier);
  AXUIElementRef window = FirstWindow(appElement);
  if (!window) {
    CFRelease(appElement);
    PrintJSON(@{@"ok": @NO, @"error": @"MUSIC_WINDOW_NOT_FOUND"});
    return 12;
  }

  NSString *albumTrackNeedle = [NSString stringWithFormat:@"-%@,", trackID];
  DebugLog(@"checking current album page");
  if (ClickAlbumTrack(appElement, albumTrackNeedle, 30)) {
    CFRelease(window);
    CFRelease(appElement);
    usleep(1200000);
    [music hide];
    PrintJSON(@{@"ok": @YES, @"trackId": trackID});
    return 0;
  }

  DebugLog(@"finding sidebar");
  AXUIElementRef outline = FindElement(window, ^BOOL(AXUIElementRef element) {
    return [StringAttribute(element, kAXRoleAttribute) isEqualToString:(__bridge NSString *)kAXOutlineRole];
  }, 0);
  if (outline) {
    DebugLog(@"opening search");
    NSArray *rows = Children(outline);
    if (rows.count) {
      CGPoint searchPoint = CGPointZero;
      if (ElementCenter((__bridge AXUIElementRef)rows[0], &searchPoint)) Click(searchPoint, 1);
    }
    CFRelease(outline);
  }

  DebugLog(@"waiting for search field");
  AXUIElementRef searchField = NULL;
  for (NSInteger attempt = 0; attempt < 30 && !searchField; attempt++) {
    if (window) CFRelease(window);
    window = FirstWindow(appElement);
    searchField = FindElement(window, ^BOOL(AXUIElementRef element) {
      return [StringAttribute(element, kAXRoleAttribute) isEqualToString:(__bridge NSString *)kAXTextFieldRole];
    }, 0);
    if (!searchField) usleep(100000);
  }
  DebugLog(searchField ? @"setting search query" : @"search field unavailable");
  if (!searchField || !SetTextValue(searchField, query)) {
    if (searchField) CFRelease(searchField);
    CFRelease(window);
    CFRelease(appElement);
    PrintJSON(@{@"ok": @NO, @"error": @"MUSIC_SEARCH_UNAVAILABLE"});
    return 13;
  }
  CFRelease(searchField);

  NSString *topResultNeedle = [NSString stringWithFormat:@"top-search-section-top-%@", trackID];
  AXUIElementRef trackElement = NULL;
  DebugLog(@"waiting for exact search result");
  for (NSInteger attempt = 0; attempt < 100 && !trackElement; attempt++) {
    if (window) CFRelease(window);
    window = FirstWindow(appElement);
    trackElement = FindElement(window, ^BOOL(AXUIElementRef element) {
      NSString *identifier = StringAttribute(element, kAXIdentifierAttribute);
      return [identifier containsString:topResultNeedle]
        || ([identifier containsString:@"TrackLockup"] && [identifier containsString:albumTrackNeedle]);
    }, 0);
    if (!trackElement) usleep(100000);
  }

  if (!trackElement) {
    CFRelease(window);
    CFRelease(appElement);
    PrintJSON(@{@"ok": @NO, @"error": @"APPLE_MUSIC_TRACK_NOT_FOUND"});
    return 14;
  }

  DebugLog(@"opening exact search result");
  CGPoint point = CGPointZero;
  BOOL hasPoint = ElementCenter(trackElement, &point);
  CFRelease(trackElement);
  CFRelease(window);
  window = NULL;
  if (!hasPoint) {
    CFRelease(appElement);
    PrintJSON(@{@"ok": @NO, @"error": @"APPLE_MUSIC_TRACK_NOT_VISIBLE"});
    return 15;
  }

  Click(point, 2);
  usleep(700000);

  DebugLog(@"waiting for album track row");
  if (!ClickAlbumTrack(appElement, albumTrackNeedle, 100)) {
    CFRelease(appElement);
    PrintJSON(@{@"ok": @NO, @"error": @"APPLE_MUSIC_ALBUM_TRACK_NOT_FOUND"});
    return 16;
  }
  CFRelease(appElement);
  usleep(1200000);
  DebugLog(@"hiding Music");
  [music hide];
  PrintJSON(@{@"ok": @YES, @"trackId": trackID});
  return 0;
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    if (argc < 2) {
      PrintJSON(@{@"ok": @NO, @"error": @"COMMAND_REQUIRED"});
      return 2;
    }
    NSString *command = [NSString stringWithUTF8String:argv[1]];
    if ([command isEqualToString:@"status"]) {
      BOOL trusted = AccessibilityTrusted(NO);
      NSString *accountName = trusted ? MusicAccountName() : @"";
      PrintJSON(@{
        @"ok": @YES,
        @"accessibilityTrusted": @(trusted),
        @"accountName": accountName,
        @"signedIn": @(accountName.length > 0),
      });
      return 0;
    }
    if ([command isEqualToString:@"request-accessibility"]) {
      BOOL trusted = AccessibilityTrusted(YES);
      PrintJSON(@{@"ok": @(trusted), @"accessibilityTrusted": @(trusted),
                  @"error": trusted ? @"" : @"ACCESSIBILITY_REQUIRED"});
      return trusted ? 0 : 10;
    }
    if ([command isEqualToString:@"play"] && argc >= 4) {
      return PlayTrack([NSString stringWithUTF8String:argv[2]],
                       [NSString stringWithUTF8String:argv[3]]);
    }
    PrintJSON(@{@"ok": @NO, @"error": @"UNKNOWN_COMMAND"});
    return 3;
  }
}
