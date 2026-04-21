#include "macoswindow.h"

#include <QWindow>

#import <AppKit/AppKit.h>

void configureMacWindowForTransparentTitleBar(QWindow *window) {
    if (!window) {
        return;
    }

    NSView *nativeView = reinterpret_cast<NSView *>(window->winId());
    if (!nativeView) {
        return;
    }

    NSWindow *nativeWindow = nativeView.window;
    if (!nativeWindow) {
        return;
    }

    nativeWindow.styleMask |= NSWindowStyleMaskTitled;
    nativeWindow.styleMask |= NSWindowStyleMaskClosable;
    nativeWindow.styleMask |= NSWindowStyleMaskMiniaturizable;
    nativeWindow.styleMask |= NSWindowStyleMaskResizable;
    nativeWindow.movableByWindowBackground = YES;
    nativeWindow.titleVisibility = NSWindowTitleHidden;
    nativeWindow.titlebarAppearsTransparent = YES;
    nativeWindow.styleMask |= NSWindowStyleMaskFullSizeContentView;
    nativeWindow.backgroundColor = NSColor.blackColor;

    NSButton *closeButton = [nativeWindow standardWindowButton:NSWindowCloseButton];
    NSButton *miniButton = [nativeWindow standardWindowButton:NSWindowMiniaturizeButton];
    NSButton *zoomButton = [nativeWindow standardWindowButton:NSWindowZoomButton];
    closeButton.hidden = YES;
    miniButton.hidden = YES;
    zoomButton.hidden = YES;
}
