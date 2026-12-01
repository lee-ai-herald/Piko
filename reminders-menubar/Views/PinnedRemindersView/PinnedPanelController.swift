import Cocoa
import QuartzCore
import SwiftUI

private final class PinnedFloatingPanel: NSPanel {
    /// Set across system sleep, display sleep, and screen lock/unlock so the next mouse interaction
    /// cleanly re-establishes WindowServer key-window routing even if AppKit's local key state went stale.
    var needsKeyFocusRecovery = false

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        !styleMask.contains(.nonactivatingPanel)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            ensureInteractiveKeyFocus(for: event)
        }
        super.sendEvent(event)
    }

    private func ensureInteractiveKeyFocus(for event: NSEvent) {
        // Never steal focus from a presented modal sheet or react to clicks in the outer shadow margin.
        guard attachedSheet == nil, contentView?.hitTest(event.locationInWindow) != nil else { return }

        let isNonActivating = styleMask.contains(.nonactivatingPanel)
        if isNonActivating {
            if needsKeyFocusRecovery {
                needsKeyFocusRecovery = false
                if isKeyWindow {
                    // Break stale AppKit key state so WindowServer re-grants key focus cleanly.
                    makeFirstResponder(nil)
                    orderOut(nil)
                }
                orderFrontRegardless()
                makeKey()
            } else if !isKeyWindow {
                makeKey()
            }
        } else {
            needsKeyFocusRecovery = false
            if !NSApp.isActive {
                NSApp.activate(ignoringOtherApps: true)
            }
            if !isKeyWindow {
                makeKeyAndOrderFront(nil)
            }
        }
    }
}

/// AppKit-backed drag region placed strictly in empty header space so dragging
/// the borderless panel is 100% smooth without overlapping any SwiftUI buttons.
struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DraggableAreaNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class DraggableAreaNSView: NSView {
    override var mouseDownCanMoveWindow: Bool {
        true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

/// AppKit-backed bottom-right resize handle using screen coordinates (`NSEvent.mouseLocation`)
/// to completely eliminate SwiftUI `.global` coordinate feedback jitter during window resizing.
struct WindowResizeHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        ResizeHandleNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class ResizeHandleNSView: NSView {
    private var initialMouseScreenLocation: NSPoint = .zero
    private var initialWindowFrame: NSRect = .zero

    override var mouseDownCanMoveWindow: Bool {
        false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        initialMouseScreenLocation = NSEvent.mouseLocation
        initialWindowFrame = window.frame
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let current = NSEvent.mouseLocation
        let dx = current.x - initialMouseScreenLocation.x
        let dy = initialMouseScreenLocation.y - current.y // dragging downward increases height

        let minSize = window.minSize
        let maxSize = window.maxSize
        let inset = PinnedPanelController.shadowInset
        let visibleFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        let maxAllowedWidth = visibleFrame.map { min(maxSize.width, max(minSize.width, ($0.maxX + inset) - initialWindowFrame.minX)) } ?? maxSize.width
        let maxAllowedHeight = visibleFrame.map { min(maxSize.height, max(minSize.height, initialWindowFrame.maxY - ($0.minY - inset))) } ?? maxSize.height
        let newWidth = max(minSize.width, min(maxAllowedWidth, initialWindowFrame.width + dx))
        let newHeight = max(minSize.height, min(maxAllowedHeight, initialWindowFrame.height + dy))
        let newOriginY = initialWindowFrame.maxY - newHeight

        let newFrame = NSRect(x: initialWindowFrame.minX, y: newOriginY, width: newWidth, height: newHeight)
        window.setFrame(newFrame, display: true, animate: false)
    }

    override func mouseUp(with event: NSEvent) {
        Task { @MainActor in
            PinnedPanelController.shared.finishManualResize()
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .rmbDiagonalResize)
    }
}

/// AppKit container hosting a SwiftUI `NSHostingView` inside a transparent GPU shadow margin.
/// Keeping `NSHostingView` as a subview (instead of `panel.contentView`) prevents SwiftUI from
/// overwriting `panel.minSize`/`maxSize` on macOS 13+, while making the outer shadow inset
/// 100% click-through so desktop windows receive mouse events right up to the visible card border.
private final class ShadowPassthroughContainerView: NSView {
    var cardInset: CGFloat = PinnedPanelController.shadowInset

    init<Content: View>(rootView: Content, frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        autoresizingMask = [.width, .height]

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.wantsLayer = true
        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let cardRect = bounds.insetBy(dx: cardInset, dy: cardInset)
        guard cardRect.contains(point) else { return nil }
        return super.hitTest(point)
    }
}

@MainActor
final class PinnedPanelController: NSObject, NSWindowDelegate, ObservableObject {
    static let shared = PinnedPanelController()

    /// Transparent outer padding around each floating card so crisp SwiftUI/GPU shadows
    /// and spring transitions never clip and WindowServer never recomputes alpha-mask shadows.
    static let shadowInset: CGFloat = 22

    static let defaultSize = NSSize(width: 880, height: 580)
    static let minExpandedSize = NSSize(width: 360, height: 340)
    static let maxExpandedSize = NSSize(width: 1_440, height: 980)

    static let miniWidth: CGFloat = 336
    static let miniPomodoroHeight: CGFloat = 138
    static let miniDefaultListHeight: CGFloat = 436
    static let minMiniListSize = NSSize(width: 312, height: 280)
    static let maxMiniListSize = NSSize(width: 460, height: 780)

    static let collapsedHeight: CGFloat = 44
    private static let defaultScreenInset: CGFloat = 22
    private static let cornerInset: CGFloat = 22

    private static let smoothFrameEase = CAMediaTimingFunction(controlPoints: 0.22, 0.94, 0.32, 1.0)
    private static let fadeOutCurve = CAMediaTimingFunction(controlPoints: 0.32, 0.0, 0.22, 1.0)
    private static let fadeInCurve = CAMediaTimingFunction(controlPoints: 0.16, 0.90, 0.28, 1.0)

    @Published private(set) var isCornerMiniMode = false

    /// Persistent dual panels: keeps both the full workspace and corner mini panel warm in memory
    /// so transitions fire on the very next VSync (< 1ms click latency) via pure CoreAnimation GPU transforms.
    private var mainPanel: PinnedFloatingPanel?
    private var miniPanel: PinnedFloatingPanel?
    private var hasScheduledMiniPrewarm = false
    private var pendingMainPanelRecreation = false
    private weak var pendingPomodoroSheetHost: PinnedFloatingPanel?

    private var expandedCardFrameBeforeSpecialMode: NSRect?
    private var customMiniListSize = NSSize(width: miniWidth, height: miniDefaultListHeight)
    private var isProgrammaticFrameUpdate = false
    private var modeTransitionToken = 0
    private var frameAnimationToken = 0
    private var pendingFrameSaveWork: DispatchWorkItem?
    private var pendingFrameToSave: NSRect?
    private var wakeRecoveryWork: DispatchWorkItem?
    private var defaultCenterObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    private override init() {
        super.init()
        let screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clampPanelsToVisibleScreens()
            }
        }
        defaultCenterObservers = [screenObserver]

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let sleepNames: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification
        ]
        let wakeNames: [Notification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification
        ]
        workspaceObservers = sleepNames.map { name in
            workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.markPanelsForWakeRecovery()
                }
            }
        } + wakeNames.map { name in
            workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemWakeOrUnlock()
                }
            }
        }

        let distributedCenter = DistributedNotificationCenter.default()
        let lockObserver = distributedCenter.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.markPanelsForWakeRecovery()
            }
        }
        let unlockObserver = distributedCenter.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWakeOrUnlock()
            }
        }
        distributedObservers = [lockObserver, unlockObserver]
    }

    deinit {
        for observer in defaultCenterObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        for observer in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    private func markPanelsForWakeRecovery() {
        mainPanel?.needsKeyFocusRecovery = true
        miniPanel?.needsKeyFocusRecovery = true
    }

    private func handleSystemWakeOrUnlock() {
        markPanelsForWakeRecovery()
        wakeRecoveryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.performPostWakeRecovery()
            }
        }
        wakeRecoveryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func performPostWakeRecovery() {
        wakeRecoveryWork = nil
        clampPanelsToVisibleScreens()

        guard PinnedRemindersStore.shared.isPanelVisible else { return }
        guard let panel = activePanel, panel.isVisible, !panel.isMiniaturized else { return }

        // If the user already clicked and recovered focus before this settle timer fired, avoid interrupting input.
        guard panel.needsKeyFocusRecovery else { return }

        if let sheet = panel.attachedSheet {
            if isCornerMiniMode {
                applyMiniWindowLevel(to: panel)
            } else {
                applyMainWindowLevel(to: panel)
            }
            sheet.makeFirstResponder(nil)
            sheet.orderFrontRegardless()
            panel.needsKeyFocusRecovery = false
            return
        }

        // Re-register the visible panel with WindowServer cleanly after sleep/lock so stale key-window
        // and input-context state never blocks direct text editing on wake.
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        if isCornerMiniMode {
            applyMiniWindowLevel(to: panel)
        } else {
            applyMainWindowLevel(to: panel)
        }

        let nonPanelKeyWindow = (NSApp.keyWindow != nil && !(NSApp.keyWindow is NSPanel)) ? NSApp.keyWindow : nil
        if let keyWin = nonPanelKeyWindow, keyWin !== panel {
            panel.order(.below, relativeTo: keyWin.windowNumber)
        } else if isCornerMiniMode || UserPreferences.shared.isBoardAlwaysOnTop {
            panel.orderFrontRegardless()
        } else {
            panel.orderFront(nil)
        }
        panel.needsKeyFocusRecovery = false
    }

    func flushPendingFrameSave() {
        pendingFrameSaveWork?.cancel()
        pendingFrameSaveWork = nil
        if let frame = pendingFrameToSave {
            pendingFrameToSave = nil
            UserPreferences.shared.pinnedPanelFrame = frame
        }
    }

    private func paddedWindowFrame(for cardFrame: NSRect) -> NSRect {
        cardFrame.insetBy(dx: -Self.shadowInset, dy: -Self.shadowInset)
    }

    private func cardFrame(from windowFrame: NSRect) -> NSRect {
        windowFrame.insetBy(dx: Self.shadowInset, dy: Self.shadowInset)
    }

    private func paddedSize(for cardSize: NSSize) -> NSSize {
        NSSize(width: cardSize.width + Self.shadowInset * 2, height: cardSize.height + Self.shadowInset * 2)
    }

    private func scheduleMiniPrewarmIfNeeded() {
        guard !hasScheduledMiniPrewarm, miniPanel == nil else { return }
        hasScheduledMiniPrewarm = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [weak self] in
            guard let self, self.miniPanel == nil else { return }
            _ = self.ensureMiniPanel(for: PinnedRemindersStore.shared.activeTab)
        }
    }

    private func resetLayerImmediately(of panel: NSPanel?) {
        guard let layer = panel?.contentView?.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAllAnimations()
        layer.transform = CATransform3DIdentity
        layer.opacity = 1.0
        layer.shouldRasterize = false
        CATransaction.commit()
    }

    private func pivotTransform(
        on layer: CALayer,
        pivot: CGPoint,
        scale: CGFloat,
        tx: CGFloat,
        ty: CGFloat
    ) -> CATransform3D {
        let ax = layer.bounds.width * layer.anchorPoint.x
        let ay = layer.bounds.height * layer.anchorPoint.y
        let dx = pivot.x - ax
        let dy = pivot.y - ay
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, dx + tx, dy + ty, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -dx, -dy, 0)
        return t
    }

    private func makeSpringAnimation(
        keyPath: String,
        from: Any,
        to: Any,
        stiffness: CGFloat = 330,
        damping: CGFloat = 29
    ) -> CASpringAnimation {
        let anim = CASpringAnimation(keyPath: keyPath)
        anim.mass = 1.0
        anim.stiffness = stiffness
        anim.damping = damping
        anim.initialVelocity = 0
        anim.fromValue = from
        anim.toValue = to
        anim.duration = anim.settlingDuration
        anim.fillMode = .both
        return anim
    }

    private func makeBasicAnimation(
        keyPath: String,
        from: Any,
        to: Any,
        duration: CFTimeInterval,
        curve: CAMediaTimingFunction
    ) -> CABasicAnimation {
        let anim = CABasicAnimation(keyPath: keyPath)
        anim.fromValue = from
        anim.toValue = to
        anim.duration = duration
        anim.timingFunction = curve
        anim.fillMode = .both
        return anim
    }

    private func runInstantGPUTransition(
        outgoing: NSPanel,
        incoming: NSPanel,
        outgoingCardFrame: NSRect,
        incomingCardFrame: NSRect,
        expanding: Bool,
        token: Int
    ) {
        guard let outView = outgoing.contentView,
              let inView = incoming.contentView else {
            outgoing.orderOut(nil)
            incoming.alphaValue = 1
            incoming.orderFrontRegardless()
            incoming.makeKey()
            return
        }

        outView.wantsLayer = true
        inView.wantsLayer = true
        guard let outLayer = outView.layer, let inLayer = inView.layer else {
            outgoing.orderOut(nil)
            incoming.alphaValue = 1
            incoming.orderFrontRegardless()
            incoming.makeKey()
            return
        }

        let outScaleFactor = outgoing.backingScaleFactor > 0 ? outgoing.backingScaleFactor : 2.0
        let inScaleFactor = incoming.backingScaleFactor > 0 ? incoming.backingScaleFactor : 2.0

        // Compute directional vector between visible card centers (capped cleanly within shadowInset)
        let rawDx = incomingCardFrame.midX - outgoingCardFrame.midX
        let rawDy = incomingCardFrame.midY - outgoingCardFrame.midY
        let dist = hypot(rawDx, rawDy)
        let dirX: CGFloat = dist > 4 ? (rawDx / dist) : (expanding ? -0.85 : 0.85)
        let dirY: CGFloat = dist > 4 ? (rawDy / dist) : (expanding ? -0.52 : 0.52)

        let outTravel: CGFloat = 16
        let inTravel: CGFloat = 18

        // Pivot point on incoming card pointing directly toward the outgoing card
        let inPivotX = (outgoingCardFrame.midX - incoming.frame.minX).constrainedTo(
            min: Self.shadowInset + incomingCardFrame.width * 0.15,
            max: Self.shadowInset + incomingCardFrame.width * 0.92
        )
        let inPivotY = (outgoingCardFrame.midY - incoming.frame.minY).constrainedTo(
            min: Self.shadowInset + incomingCardFrame.height * 0.15,
            max: Self.shadowInset + incomingCardFrame.height * 0.92
        )
        let inPivot = CGPoint(x: inPivotX, y: inPivotY)

        // Pivot point on outgoing card pointing toward the incoming card
        let outPivotX = (incomingCardFrame.midX - outgoing.frame.minX).constrainedTo(
            min: Self.shadowInset + outgoingCardFrame.width * 0.15,
            max: Self.shadowInset + outgoingCardFrame.width * 0.92
        )
        let outPivotY = (incomingCardFrame.midY - outgoing.frame.minY).constrainedTo(
            min: Self.shadowInset + outgoingCardFrame.height * 0.15,
            max: Self.shadowInset + outgoingCardFrame.height * 0.92
        )
        let outPivot = CGPoint(x: outPivotX, y: outPivotY)

        let inStartTransform = pivotTransform(
            on: inLayer,
            pivot: inPivot,
            scale: expanding ? 0.88 : 0.86,
            tx: -dirX * inTravel,
            ty: -dirY * inTravel
        )
        let outEndTransform = pivotTransform(
            on: outLayer,
            pivot: outPivot,
            scale: expanding ? 0.90 : 0.88,
            tx: dirX * outTravel,
            ty: dirY * outTravel
        )

        // GPU-rasterize each window into a single Metal texture (< 0.5ms on GPU, ZERO CPU cacheDisplay!)
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        outLayer.removeAllAnimations()
        outLayer.shouldRasterize = true
        outLayer.rasterizationScale = outScaleFactor

        inLayer.removeAllAnimations()
        inLayer.shouldRasterize = true
        inLayer.rasterizationScale = inScaleFactor
        inLayer.transform = inStartTransform
        inLayer.opacity = 0.0

        CATransaction.commit()

        incoming.alphaValue = 1
        if let floatingIncoming = incoming as? PinnedFloatingPanel {
            floatingIncoming.needsKeyFocusRecovery = false
        }
        incoming.orderFrontRegardless()
        incoming.makeKey()

        // Submit pure CoreAnimation Metal spring animations immediately — ZERO delay, locked 120Hz!
        let inSpring = makeSpringAnimation(
            keyPath: "transform",
            from: NSValue(caTransform3D: inStartTransform),
            to: NSValue(caTransform3D: CATransform3DIdentity),
            stiffness: expanding ? 310 : 340,
            damping: expanding ? 28 : 30
        )
        let inOpacityAnim = makeBasicAnimation(
            keyPath: "opacity",
            from: 0.0,
            to: 1.0,
            duration: 0.18,
            curve: Self.fadeInCurve
        )
        let outTransformAnim = makeBasicAnimation(
            keyPath: "transform",
            from: NSValue(caTransform3D: CATransform3DIdentity),
            to: NSValue(caTransform3D: outEndTransform),
            duration: 0.18,
            curve: Self.fadeOutCurve
        )
        let outOpacityAnim = makeBasicAnimation(
            keyPath: "opacity",
            from: 1.0,
            to: 0.0,
            duration: 0.16,
            curve: Self.fadeOutCurve
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        inLayer.transform = CATransform3DIdentity
        inLayer.opacity = 1.0
        inLayer.add(inSpring, forKey: "piko_in_transform")
        inLayer.add(inOpacityAnim, forKey: "piko_in_opacity")

        outLayer.transform = outEndTransform
        outLayer.opacity = 0.0
        outLayer.add(outTransformAnim, forKey: "piko_out_transform")
        outLayer.add(outOpacityAnim, forKey: "piko_out_opacity")

        CATransaction.commit()

        // Cleanly hide outgoing panel as soon as its fade finishes
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.19) { [weak self, weak outgoing] in
            guard let self, self.modeTransitionToken == token else { return }
            outgoing?.orderOut(nil)
            self.resetLayerImmediately(of: outgoing)
        }

        // Disable GPU rasterization once spring settles so text returns to native subpixel sharpness
        let settleDelay = min(0.42, max(0.28, inSpring.settlingDuration * 0.85))
        DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay) { [weak self, weak incoming] in
            guard let self, self.modeTransitionToken == token else { return }
            guard let layer = incoming?.contentView?.layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.shouldRasterize = false
            CATransaction.commit()
        }
    }

    var isAnyPanelVisible: Bool {
        (mainPanel?.isVisible == true) || (miniPanel?.isVisible == true)
    }

    private var activePanel: PinnedFloatingPanel? {
        isCornerMiniMode ? miniPanel : mainPanel
    }

    var isVisiblePanelInForeground: Bool {
        if isCornerMiniMode {
            guard let miniPanel, miniPanel.isVisible else { return false }
            return !miniPanel.needsKeyFocusRecovery
        }
        guard let mainPanel, mainPanel.isVisible else { return false }
        if UserPreferences.shared.isBoardAlwaysOnTop {
            return !mainPanel.needsKeyFocusRecovery
        }
        return NSApp.isActive && mainPanel.isKeyWindow && !mainPanel.needsKeyFocusRecovery
    }

    func show() {
        modeTransitionToken += 1
        resetLayerImmediately(of: mainPanel)
        resetLayerImmediately(of: miniPanel)

        if isCornerMiniMode {
            let currentTab = PinnedRemindersStore.shared.activeTab
            let mini = ensureMiniPanel(for: currentTab)
            mainPanel?.orderOut(nil)
            if !mini.isVisible {
                let screenFrame = currentVisibleFrame(for: mini)
                let size = clampedMiniSize(for: currentTab, in: screenFrame)
                let currentCard = cardFrame(from: mini.frame)
                let maxCardRightX = screenFrame.maxX - Self.shadowInset
                let originX = (currentCard.maxX - size.width).constrainedTo(
                    min: screenFrame.minX,
                    max: max(screenFrame.minX, maxCardRightX - size.width)
                )
                let maxCardTopY = screenFrame.maxY - Self.shadowInset
                let originY = (currentCard.maxY - size.height).constrainedTo(
                    min: screenFrame.minY,
                    max: max(screenFrame.minY, maxCardTopY - size.height)
                )
                let targetCard = NSRect(x: originX, y: originY, width: size.width, height: size.height)
                let targetWindow = paddedWindowFrame(for: targetCard)
                configureMiniConstraints(for: currentTab, on: mini, cardWidth: targetCard.width)
                isProgrammaticFrameUpdate = true
                mini.setFrame(targetWindow, display: false)
                mini.layoutIfNeeded()
                isProgrammaticFrameUpdate = false
            } else if mini.needsKeyFocusRecovery && mini.attachedSheet == nil {
                mini.makeFirstResponder(nil)
                mini.orderOut(nil)
            }
            applyMiniWindowLevel(to: mini)
            mini.needsKeyFocusRecovery = false
            mini.alphaValue = 1
            mini.orderFrontRegardless()
            mini.makeKey()
            return
        }

        let panel = ensureMainPanel()
        miniPanel?.orderOut(nil)
        clampMainPanelToVisibleScreens(panel, display: false)
        if PinnedRemindersStore.shared.isCollapsed {
            applyCollapsedState(true)
        }
        if panel.isVisible && panel.needsKeyFocusRecovery && panel.attachedSheet == nil {
            panel.makeFirstResponder(nil)
            panel.orderOut(nil)
        }
        applyMainWindowLevel(to: panel)
        panel.needsKeyFocusRecovery = false
        panel.alphaValue = 1
        if UserPreferences.shared.isBoardAlwaysOnTop {
            panel.orderFrontRegardless()
            panel.makeKey()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
        scheduleMiniPrewarmIfNeeded()
    }

    func toggleAlwaysOnTop() {
        UserPreferences.shared.isBoardAlwaysOnTop.toggle()
    }

    @discardableResult
    func focusAttachedSheetIfNeeded() -> Bool {
        guard var sheet = activePanel?.attachedSheet else { return false }
        while let child = sheet.attachedSheet {
            sheet = child
        }
        if NSApp.isHidden {
            NSApp.unhide(nil)
        }
        if sheet.isVisible {
            if !NSApp.isActive {
                NSApp.activate(ignoringOtherApps: true)
            }
            sheet.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func syncWindowLevelFromPreferences() {
        guard let existing = mainPanel else { return }
        let wantsNonActivating = UserPreferences.shared.isBoardAlwaysOnTop
        let needsRecreation = existing.styleMask.contains(.nonactivatingPanel) != wantsNonActivating

        // AppKit only syncs WindowServer's `_preventsActivation` tag during `NSPanel.init`;
        // mutating `.nonactivatingPanel` on a live `styleMask` leaves WindowServer desynced.
        // Rebuild the panel in-place (preserving exact frame & constraints) whenever the mode flips.
        if needsRecreation {
            if existing.attachedSheet != nil {
                pendingMainPanelRecreation = true
                applyMainWindowLevel(to: existing)
                return
            }

            pendingMainPanelRecreation = false
            modeTransitionToken += 1
            frameAnimationToken += 1
            isProgrammaticFrameUpdate = false
            QuickNotesStore.shared.flushPendingSave()

            let wasVisible = existing.isVisible
            let savedFrame = existing.frame
            let savedMinSize = existing.minSize
            let savedMaxSize = existing.maxSize
            let settingsKeyWindow = (NSApp.keyWindow != nil && !(NSApp.keyWindow is NSPanel)) ? NSApp.keyWindow : nil

            existing.delegate = nil
            existing.orderOut(nil)
            existing.close()
            self.mainPanel = nil

            let rebuilt = createMainPanel(
                initialWindowFrame: savedFrame,
                wantsNonActivating: wantsNonActivating,
                minSize: savedMinSize,
                maxSize: savedMaxSize
            )
            self.mainPanel = rebuilt

            if wasVisible && !isCornerMiniMode && PinnedRemindersStore.shared.isPanelVisible {
                rebuilt.alphaValue = 1
                if let settingsKeyWindow {
                    rebuilt.order(.below, relativeTo: settingsKeyWindow.windowNumber)
                } else if wantsNonActivating {
                    rebuilt.orderFrontRegardless()
                    rebuilt.makeKey()
                } else {
                    NSApp.activate(ignoringOtherApps: true)
                    rebuilt.makeKeyAndOrderFront(nil)
                }
            }
            return
        }

        pendingMainPanelRecreation = false
        applyMainWindowLevel(to: existing)
        let settingsIsActive = NSApp.keyWindow != nil && !(NSApp.keyWindow is NSPanel)
        if !isCornerMiniMode && wantsNonActivating && PinnedRemindersStore.shared.isPanelVisible && !settingsIsActive {
            existing.orderFrontRegardless()
        }
    }

    private func applyMainWindowLevel(to panel: NSPanel) {
        if UserPreferences.shared.isBoardAlwaysOnTop {
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .managed, .fullScreenAuxiliary, .ignoresCycle]
        } else {
            panel.isFloatingPanel = false
            panel.level = .normal
            panel.collectionBehavior = [.managed, .participatesInCycle]
        }
    }

    private func applyMiniWindowLevel(to panel: NSPanel) {
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .managed, .fullScreenAuxiliary, .ignoresCycle]
    }

    func hide() {
        modeTransitionToken += 1
        frameAnimationToken += 1
        isProgrammaticFrameUpdate = false
        resetLayerImmediately(of: mainPanel)
        resetLayerImmediately(of: miniPanel)
        if let mainPanel {
            if !isCornerMiniMode && mainPanel.isVisible {
                persistCurrentFrame(for: mainPanel, immediate: true)
            } else {
                flushPendingFrameSave()
            }
            mainPanel.makeFirstResponder(nil)
            mainPanel.needsKeyFocusRecovery = false
            mainPanel.orderOut(nil)
            mainPanel.alphaValue = 1
        }
        if let miniPanel {
            miniPanel.makeFirstResponder(nil)
            miniPanel.needsKeyFocusRecovery = false
            miniPanel.orderOut(nil)
            miniPanel.alphaValue = 1
        }
    }

    private var suppressNextCollapseAnimation = false

    func resetDefaultBoardSize() {
        guard !focusAttachedSheetIfNeeded() else { return }
        modeTransitionToken += 1
        frameAnimationToken += 1
        resetLayerImmediately(of: mainPanel)
        resetLayerImmediately(of: miniPanel)
        let wasMini = isCornerMiniMode
        isCornerMiniMode = false
        if PinnedRemindersStore.shared.isCollapsed {
            suppressNextCollapseAnimation = true
            PinnedRemindersStore.shared.isCollapsed = false
            suppressNextCollapseAnimation = false
        }
        PinnedRemindersStore.shared.isPanelVisible = true

        let visibleFrame = defaultScreenVisibleFrame()
        let rawTarget = NSRect(
            x: visibleFrame.maxX - Self.defaultSize.width - Self.defaultScreenInset,
            y: visibleFrame.maxY - Self.defaultSize.height - Self.defaultScreenInset,
            width: Self.defaultSize.width,
            height: Self.defaultSize.height
        )
        let targetCardFrame = clampedCardFrame(
            rawTarget,
            minSize: Self.minExpandedSize,
            maxSize: Self.maxExpandedSize
        )
        pendingFrameSaveWork?.cancel()
        pendingFrameSaveWork = nil
        pendingFrameToSave = nil
        UserPreferences.shared.pinnedPanelFrame = targetCardFrame
        expandedCardFrameBeforeSpecialMode = targetCardFrame

        let panel = ensureMainPanel()
        miniPanel?.orderOut(nil)
        miniPanel?.alphaValue = 1

        let targetWindowFrame = paddedWindowFrame(for: targetCardFrame)
        isProgrammaticFrameUpdate = true
        panel.minSize = paddedSize(for: Self.minExpandedSize)
        panel.maxSize = paddedSize(for: Self.maxExpandedSize)
        applyMainWindowLevel(to: panel)

        let bringFront: () -> Void = {
            panel.needsKeyFocusRecovery = false
            if UserPreferences.shared.isBoardAlwaysOnTop {
                panel.orderFrontRegardless()
                panel.makeKey()
            } else {
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
            }
        }

        if wasMini || !panel.isVisible {
            panel.setFrame(targetWindowFrame, display: false)
            panel.alphaValue = 1
            bringFront()
            isProgrammaticFrameUpdate = false
        } else {
            panel.alphaValue = 1
            bringFront()
            animateFrame(of: panel, to: targetWindowFrame, duration: 0.24)
        }
    }

    // MARK: - Unified Top-Right Corner Mini Window Mode

    func enterCornerMiniMode(tab: BoardTab? = nil) {
        guard !focusAttachedSheetIfNeeded() else { return }
        let targetTab = tab ?? PinnedRemindersStore.shared.activeTab
        let previousMainPanel = mainPanel
        let shouldAnimateFromMain = !isCornerMiniMode && (previousMainPanel?.isVisible == true)

        if !isCornerMiniMode {
            if let previousMainPanel, !PinnedRemindersStore.shared.isCollapsed {
                expandedCardFrameBeforeSpecialMode = cardFrame(from: previousMainPanel.frame)
                persistCurrentFrame(for: previousMainPanel, immediate: true)
            }
            isCornerMiniMode = true
        }

        PinnedRemindersStore.shared.isPanelVisible = true
        if PinnedRemindersStore.shared.isCollapsed {
            PinnedRemindersStore.shared.isCollapsed = false
        }
        PinnedRemindersStore.shared.activeTab = targetTab

        let token = nextModeTransitionToken()
        frameAnimationToken += 1
        let mini = ensureMiniPanel(for: targetTab)

        let screenFrame = previousMainPanel.map { currentVisibleFrame(for: $0) } ?? currentVisibleFrame(for: mini)
        let size = clampedMiniSize(for: targetTab, in: screenFrame)
        let cornerCardFrame = topRightCornerCardFrame(for: size, in: screenFrame)
        let cornerWindowFrame = paddedWindowFrame(for: cornerCardFrame)

        configureMiniConstraints(for: targetTab, on: mini, cardWidth: cornerCardFrame.width)
        isProgrammaticFrameUpdate = true
        mini.setFrame(cornerWindowFrame, display: false)
        mini.layoutIfNeeded()
        isProgrammaticFrameUpdate = false

        guard shouldAnimateFromMain, let outgoingMain = previousMainPanel else {
            resetLayerImmediately(of: mini)
            resetLayerImmediately(of: previousMainPanel)
            mini.needsKeyFocusRecovery = false
            mini.alphaValue = 1
            mini.orderFrontRegardless()
            mini.makeKey()
            previousMainPanel?.orderOut(nil)
            return
        }

        runInstantGPUTransition(
            outgoing: outgoingMain,
            incoming: mini,
            outgoingCardFrame: cardFrame(from: outgoingMain.frame),
            incomingCardFrame: cardFrame(from: mini.frame),
            expanding: false,
            token: token
        )
    }

    func snapPomodoroToTopRightCorner(afterDismissingSheet: Bool = false) {
        if afterDismissingSheet, let activePanel, activePanel.attachedSheet != nil {
            pendingPomodoroSheetHost = activePanel
            return
        }
        enterCornerMiniMode(tab: .pomodoro)
    }

    func snapMiniWindowToTopRightCorner() {
        guard !focusAttachedSheetIfNeeded() else { return }
        guard isCornerMiniMode, let miniPanel else {
            enterCornerMiniMode(tab: PinnedRemindersStore.shared.activeTab)
            return
        }
        let targetTab = PinnedRemindersStore.shared.activeTab
        let screenFrame = currentVisibleFrame(for: miniPanel)
        let size = clampedMiniSize(for: targetTab, in: screenFrame)
        let cornerCardFrame = topRightCornerCardFrame(for: size, in: screenFrame)
        let targetWindowFrame = paddedWindowFrame(for: cornerCardFrame)
        prepareMiniConstraintsForFrameTransition(on: miniPanel, to: targetWindowFrame)
        animateFrame(of: miniPanel, to: targetWindowFrame, duration: 0.24) { [weak self, weak miniPanel] in
            guard let self, let miniPanel else { return }
            let currentTab = PinnedRemindersStore.shared.activeTab
            self.configureMiniConstraints(
                for: currentTab,
                on: miniPanel,
                cardWidth: self.cardFrame(from: miniPanel.frame).width
            )
        }
    }

    func switchCornerMiniTab(_ tab: BoardTab) {
        guard !focusAttachedSheetIfNeeded() else { return }
        let previousTab = PinnedRemindersStore.shared.activeTab
        if previousTab == .notes && tab != .notes {
            miniPanel?.makeFirstResponder(nil)
        }
        PinnedRemindersStore.shared.activeTab = tab
        guard isCornerMiniMode, let miniPanel else { return }

        let screenFrame = currentVisibleFrame(for: miniPanel)
        let size = clampedMiniSize(for: tab, in: screenFrame)
        let currentCard = cardFrame(from: miniPanel.frame)

        // Anchor the top-right corner so the mini header bar stays completely steady when switching tabs
        let anchorMaxX = currentCard.maxX
        let anchorMaxY = currentCard.maxY
        let maxCardRightX = screenFrame.maxX - Self.shadowInset
        let originX = (anchorMaxX - size.width).constrainedTo(
            min: screenFrame.minX,
            max: max(screenFrame.minX, maxCardRightX - size.width)
        )
        let maxCardTopY = screenFrame.maxY - Self.shadowInset
        let originY = (anchorMaxY - size.height).constrainedTo(
            min: screenFrame.minY,
            max: max(screenFrame.minY, maxCardTopY - size.height)
        )
        let targetCardFrame = NSRect(x: originX, y: originY, width: size.width, height: size.height)
        let targetWindowFrame = paddedWindowFrame(for: targetCardFrame)

        if !miniPanel.isVisible {
            frameAnimationToken += 1
            configureMiniConstraints(for: tab, on: miniPanel, cardWidth: targetCardFrame.width)
            isProgrammaticFrameUpdate = true
            miniPanel.setFrame(targetWindowFrame, display: false)
            miniPanel.layoutIfNeeded()
            isProgrammaticFrameUpdate = false
            return
        }

        prepareMiniConstraintsForFrameTransition(on: miniPanel, to: targetWindowFrame)
        animateFrame(of: miniPanel, to: targetWindowFrame, duration: 0.24) { [weak self, weak miniPanel] in
            guard let self, let miniPanel else { return }
            let currentTab = PinnedRemindersStore.shared.activeTab
            self.configureMiniConstraints(
                for: currentTab,
                on: miniPanel,
                cardWidth: self.cardFrame(from: miniPanel.frame).width
            )
        }
        if PinnedRemindersStore.shared.isPanelVisible {
            miniPanel.makeKey()
        }
    }

    func exitCornerMiniMode(targetTab: BoardTab? = nil) {
        guard !focusAttachedSheetIfNeeded() else { return }
        let resolvedTab = targetTab ?? PinnedRemindersStore.shared.activeTab
        let outgoingMini = miniPanel
        let shouldAnimateFromMini = (outgoingMini?.isVisible == true)

        guard isCornerMiniMode || shouldAnimateFromMini else {
            PinnedRemindersStore.shared.activeTab = resolvedTab
            return
        }

        isCornerMiniMode = false
        PinnedRemindersStore.shared.activeTab = resolvedTab
        PinnedRemindersStore.shared.isPanelVisible = true
        if PinnedRemindersStore.shared.isCollapsed {
            PinnedRemindersStore.shared.isCollapsed = false
        }

        let token = nextModeTransitionToken()
        frameAnimationToken += 1
        let main = ensureMainPanel()
        let rawTargetCard = expandedCardFrameBeforeSpecialMode ?? restoredCardFrame()
        let targetCardFrame = clampedCardFrame(
            rawTargetCard,
            minSize: Self.minExpandedSize,
            maxSize: Self.maxExpandedSize,
            preferredScreen: outgoingMini?.screen ?? main.screen
        )
        expandedCardFrameBeforeSpecialMode = targetCardFrame
        let targetWindowFrame = paddedWindowFrame(for: targetCardFrame)

        isProgrammaticFrameUpdate = true
        main.minSize = paddedSize(for: Self.minExpandedSize)
        main.maxSize = paddedSize(for: Self.maxExpandedSize)
        applyMainWindowLevel(to: main)
        if main.frame != targetWindowFrame {
            main.setFrame(targetWindowFrame, display: false)
        }
        main.layoutIfNeeded()
        isProgrammaticFrameUpdate = false

        guard shouldAnimateFromMini, let outgoingMini else {
            resetLayerImmediately(of: main)
            resetLayerImmediately(of: outgoingMini)
            main.needsKeyFocusRecovery = false
            main.alphaValue = 1
            if UserPreferences.shared.isBoardAlwaysOnTop {
                main.orderFrontRegardless()
                main.makeKey()
            } else {
                NSApp.activate(ignoringOtherApps: true)
                main.makeKeyAndOrderFront(nil)
            }
            outgoingMini?.orderOut(nil)
            return
        }

        if !UserPreferences.shared.isBoardAlwaysOnTop {
            NSApp.activate(ignoringOtherApps: true)
        }
        runInstantGPUTransition(
            outgoing: outgoingMini,
            incoming: main,
            outgoingCardFrame: cardFrame(from: outgoingMini.frame),
            incomingCardFrame: targetCardFrame,
            expanding: true,
            token: token
        )
    }

    func exitMiniPomodoroCornerMode(targetTab: BoardTab = .board) {
        exitCornerMiniMode(targetTab: targetTab)
    }

    func toggleCornerMiniMode() {
        if isCornerMiniMode && isAnyPanelVisible && PinnedRemindersStore.shared.isPanelVisible {
            exitCornerMiniMode()
        } else {
            enterCornerMiniMode(tab: PinnedRemindersStore.shared.activeTab)
        }
    }

    private func nextModeTransitionToken() -> Int {
        modeTransitionToken += 1
        return modeTransitionToken
    }

    private func animateFrame(
        of panel: NSPanel,
        to frame: NSRect,
        duration: TimeInterval,
        onComplete: (() -> Void)? = nil
    ) {
        frameAnimationToken += 1
        let token = frameAnimationToken
        isProgrammaticFrameUpdate = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = Self.smoothFrameEase
            ctx.allowsImplicitAnimation = true
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.frameAnimationToken == token else { return }
                self.isProgrammaticFrameUpdate = false
                onComplete?()
            }
        })
    }

    private func topRightCornerCardFrame(for size: NSSize, in screenFrame: NSRect) -> NSRect {
        let edgeInset = max(Self.cornerInset, Self.shadowInset)
        let maxW = max(Self.minMiniListSize.width, screenFrame.width - edgeInset)
        let maxH = max(Self.miniPomodoroHeight, screenFrame.height - edgeInset)
        let fitted = NSSize(width: min(size.width, maxW), height: min(size.height, maxH))
        let originX = (screenFrame.maxX - fitted.width - edgeInset).constrainedTo(
            min: screenFrame.minX,
            max: max(screenFrame.minX, screenFrame.maxX - Self.shadowInset - fitted.width)
        )
        let originY = (screenFrame.maxY - fitted.height - edgeInset).constrainedTo(
            min: screenFrame.minY,
            max: max(screenFrame.minY, screenFrame.maxY - Self.shadowInset - fitted.height)
        )
        return NSRect(x: originX, y: originY, width: fitted.width, height: fitted.height)
    }

    private func clampedMiniSize(for tab: BoardTab, in screenFrame: NSRect) -> NSSize {
        let base = miniSize(for: tab)
        let edgeInset = max(Self.cornerInset, Self.shadowInset)
        let maxW = max(Self.minMiniListSize.width, screenFrame.width - edgeInset)
        let maxH = max(Self.miniPomodoroHeight, screenFrame.height - edgeInset)
        return NSSize(width: min(base.width, maxW), height: min(base.height, maxH))
    }

    private func prepareMiniConstraintsForFrameTransition(on panel: NSPanel, to targetWindowFrame: NSRect) {
        let maxPaddedListSize = paddedSize(for: Self.maxMiniListSize)
        panel.minSize = NSSize(
            width: min(panel.frame.width, targetWindowFrame.width),
            height: min(panel.frame.height, targetWindowFrame.height)
        )
        panel.maxSize = NSSize(
            width: max(panel.frame.width, maxPaddedListSize.width),
            height: max(panel.frame.height, maxPaddedListSize.height)
        )
        applyMiniWindowLevel(to: panel)
    }

    private func miniSize(for tab: BoardTab) -> NSSize {
        switch tab {
        case .pomodoro:
            return NSSize(width: customMiniListSize.width, height: Self.miniPomodoroHeight)
        case .board, .clipboard, .notes:
            return customMiniListSize
        }
    }

    private func configureMiniConstraints(for tab: BoardTab, on panel: NSPanel, cardWidth: CGFloat) {
        if tab == .pomodoro {
            let clampedWidth = cardWidth.constrainedTo(
                min: Self.minMiniListSize.width,
                max: Self.maxMiniListSize.width
            )
            let fixedCardSize = NSSize(width: clampedWidth, height: Self.miniPomodoroHeight)
            let paddedFixed = paddedSize(for: fixedCardSize)
            panel.minSize = paddedFixed
            panel.maxSize = paddedFixed
        } else {
            panel.minSize = paddedSize(for: Self.minMiniListSize)
            panel.maxSize = paddedSize(for: Self.maxMiniListSize)
        }
        applyMiniWindowLevel(to: panel)
    }

    // MARK: - Collapse / Resize

    func applyCollapsedState(_ collapsed: Bool) {
        guard !suppressNextCollapseAnimation, let mainPanel, !isCornerMiniMode else { return }

        let currentCard = cardFrame(from: mainPanel.frame)
        let topLeft = NSPoint(x: currentCard.minX, y: currentCard.maxY)
        let width = currentCard.width

        let newCardFrame: NSRect
        if collapsed {
            if currentCard.height > Self.collapsedHeight + 20 {
                expandedCardFrameBeforeSpecialMode = currentCard
            }
            mainPanel.minSize = paddedSize(for: NSSize(width: Self.minExpandedSize.width, height: Self.collapsedHeight))
            mainPanel.maxSize = paddedSize(for: NSSize(width: Self.maxExpandedSize.width, height: Self.collapsedHeight))
            newCardFrame = NSRect(
                x: topLeft.x,
                y: topLeft.y - Self.collapsedHeight,
                width: width,
                height: Self.collapsedHeight
            )
        } else {
            let screenFrame = currentVisibleFrame(for: mainPanel)
            let savedHeight = expandedCardFrameBeforeSpecialMode?.height ?? Self.defaultSize.height
            let maxAllowedHeight = min(Self.maxExpandedSize.height, screenFrame.height)
            let targetHeight = max(min(Self.minExpandedSize.height, maxAllowedHeight), min(savedHeight, maxAllowedHeight))
            mainPanel.minSize = paddedSize(for: Self.minExpandedSize)
            mainPanel.maxSize = paddedSize(for: Self.maxExpandedSize)
            let originY = (topLeft.y - targetHeight).constrainedTo(
                min: screenFrame.minY,
                max: max(screenFrame.minY, screenFrame.maxY - targetHeight)
            )
            newCardFrame = NSRect(x: topLeft.x, y: originY, width: width, height: targetHeight)
        }
        animateFrame(of: mainPanel, to: paddedWindowFrame(for: newCardFrame), duration: 0.20)
    }

    func finishManualResize() {
        if isCornerMiniMode, let miniPanel {
            if PinnedRemindersStore.shared.activeTab != .pomodoro {
                customMiniListSize = cardFrame(from: miniPanel.frame).size
            }
            return
        }
        guard let mainPanel else { return }
        if !PinnedRemindersStore.shared.isCollapsed {
            expandedCardFrameBeforeSpecialMode = cardFrame(from: mainPanel.frame)
        }
        persistCurrentFrame(for: mainPanel, immediate: true)
    }

    // MARK: - NSWindowDelegate

    func windowDidEndSheet(_ notification: Notification) {
        guard let hostPanel = notification.object as? PinnedFloatingPanel else { return }
        DispatchQueue.main.async { [weak self, weak hostPanel] in
            guard let self, let hostPanel, hostPanel.attachedSheet == nil else { return }
            if self.pendingMainPanelRecreation, hostPanel === self.mainPanel {
                self.syncWindowLevelFromPreferences()
            } else if hostPanel === self.activePanel, hostPanel.isVisible {
                hostPanel.makeKey()
            }
            if self.pendingPomodoroSheetHost === hostPanel {
                self.pendingPomodoroSheetHost = nil
                self.snapPomodoroToTopRightCorner()
            }
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard !isProgrammaticFrameUpdate else { return }
        guard let window = notification.object as? NSPanel, window === mainPanel else { return }
        let currentCard = cardFrame(from: window.frame)
        if !PinnedRemindersStore.shared.isCollapsed {
            expandedCardFrameBeforeSpecialMode = currentCard
        } else if var saved = expandedCardFrameBeforeSpecialMode {
            saved.origin.x = currentCard.origin.x
            saved.origin.y = currentCard.maxY - saved.height
            expandedCardFrameBeforeSpecialMode = saved
        }
        persistCurrentFrame(for: window, immediate: false)
    }

    func windowDidResize(_ notification: Notification) {
        guard !isProgrammaticFrameUpdate else { return }
        guard let window = notification.object as? NSPanel else { return }
        if window === miniPanel {
            if PinnedRemindersStore.shared.activeTab != .pomodoro {
                customMiniListSize = cardFrame(from: window.frame).size
            }
            return
        }
        if window === mainPanel {
            if !PinnedRemindersStore.shared.isCollapsed {
                expandedCardFrameBeforeSpecialMode = cardFrame(from: window.frame)
            }
            persistCurrentFrame(for: window, immediate: false)
        }
    }

    // MARK: - Panel creation

    private func ensureMainPanel() -> PinnedFloatingPanel {
        let wantsNonActivating = UserPreferences.shared.isBoardAlwaysOnTop
        if let existing = mainPanel {
            if existing.styleMask.contains(.nonactivatingPanel) != wantsNonActivating,
               existing.attachedSheet == nil {
                syncWindowLevelFromPreferences()
                if let rebuilt = mainPanel {
                    return rebuilt
                }
            }
            return existing
        }

        let initialCardFrame = restoredCardFrame()
        expandedCardFrameBeforeSpecialMode = initialCardFrame
        let initialWindowFrame = paddedWindowFrame(for: initialCardFrame)

        let newPanel = createMainPanel(
            initialWindowFrame: initialWindowFrame,
            wantsNonActivating: wantsNonActivating
        )
        self.mainPanel = newPanel
        return newPanel
    }

    private func createMainPanel(
        initialWindowFrame: NSRect,
        wantsNonActivating: Bool,
        minSize: NSSize? = nil,
        maxSize: NSSize? = nil
    ) -> PinnedFloatingPanel {
        let styleMask: NSWindow.StyleMask = wantsNonActivating
            ? [.borderless, .nonactivatingPanel, .resizable]
            : [.borderless, .resizable]

        let newPanel = PinnedFloatingPanel(
            contentRect: initialWindowFrame,
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        newPanel.title = AppConstants.appName
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        // Disable WindowServer's dynamic alpha-mask shadow so GPU layer transitions run at locked 120Hz;
        // crisp drop shadow is rendered inside the padded card layer.
        newPanel.hasShadow = false
        newPanel.animationBehavior = .none
        newPanel.hidesOnDeactivate = false
        newPanel.isMovableByWindowBackground = false
        newPanel.isReleasedWhenClosed = false
        applyMainWindowLevel(to: newPanel)
        newPanel.minSize = minSize ?? paddedSize(for: Self.minExpandedSize)
        newPanel.maxSize = maxSize ?? paddedSize(for: Self.maxExpandedSize)
        newPanel.delegate = self

        newPanel.contentView = ShadowPassthroughContainerView(
            rootView: PinnedPanelView(),
            frame: NSRect(origin: .zero, size: initialWindowFrame.size)
        )

        isProgrammaticFrameUpdate = true
        newPanel.setFrame(initialWindowFrame, display: false)
        isProgrammaticFrameUpdate = false
        return newPanel
    }

    private func ensureMiniPanel(for tab: BoardTab) -> PinnedFloatingPanel {
        if let existing = miniPanel {
            return existing
        }

        let visibleFrame = defaultScreenVisibleFrame()
        let size = clampedMiniSize(for: tab, in: visibleFrame)
        let initialCardFrame = topRightCornerCardFrame(for: size, in: visibleFrame)
        let initialWindowFrame = paddedWindowFrame(for: initialCardFrame)

        let newPanel = PinnedFloatingPanel(
            contentRect: initialWindowFrame,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        newPanel.title = "\(AppConstants.appName) 小窗"
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.animationBehavior = .none
        newPanel.hidesOnDeactivate = false
        newPanel.isMovableByWindowBackground = false
        newPanel.isReleasedWhenClosed = false
        configureMiniConstraints(for: tab, on: newPanel, cardWidth: size.width)
        newPanel.delegate = self

        newPanel.contentView = ShadowPassthroughContainerView(
            rootView: CornerMiniWindowView(),
            frame: NSRect(origin: .zero, size: initialWindowFrame.size)
        )

        isProgrammaticFrameUpdate = true
        newPanel.setFrame(initialWindowFrame, display: false)
        isProgrammaticFrameUpdate = false

        self.miniPanel = newPanel
        return newPanel
    }

    // MARK: - Frame helpers

    private func persistCurrentFrame(for panel: NSPanel, immediate: Bool = false) {
        var frameToSave = cardFrame(from: panel.frame)
        if PinnedRemindersStore.shared.isCollapsed {
            let expandedHeight = max(Self.minExpandedSize.height, expandedCardFrameBeforeSpecialMode?.height ?? Self.defaultSize.height)
            frameToSave.origin.y = frameToSave.maxY - expandedHeight
            frameToSave.size.height = expandedHeight
        }

        pendingFrameSaveWork?.cancel()
        pendingFrameSaveWork = nil

        if immediate {
            pendingFrameToSave = nil
            UserPreferences.shared.pinnedPanelFrame = frameToSave
            return
        }

        pendingFrameToSave = frameToSave
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, let pending = self.pendingFrameToSave else { return }
                self.pendingFrameToSave = nil
                self.pendingFrameSaveWork = nil
                UserPreferences.shared.pinnedPanelFrame = pending
            }
        }
        pendingFrameSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func clampMainPanelToVisibleScreens(_ panel: NSPanel, display: Bool) {
        let curCard = cardFrame(from: panel.frame)
        let isCollapsed = PinnedRemindersStore.shared.isCollapsed
        let minSz = isCollapsed
            ? NSSize(width: Self.minExpandedSize.width, height: Self.collapsedHeight)
            : Self.minExpandedSize
        let maxSz = isCollapsed
            ? NSSize(width: Self.maxExpandedSize.width, height: Self.collapsedHeight)
            : Self.maxExpandedSize
        let clamped = clampedCardFrame(curCard, minSize: minSz, maxSize: maxSz, preferredScreen: panel.screen)
        let targetWin = paddedWindowFrame(for: clamped)
        if abs(panel.frame.minX - targetWin.minX) > 1
            || abs(panel.frame.minY - targetWin.minY) > 1
            || abs(panel.frame.width - targetWin.width) > 1
            || abs(panel.frame.height - targetWin.height) > 1 {
            isProgrammaticFrameUpdate = true
            panel.setFrame(targetWin, display: display)
            isProgrammaticFrameUpdate = false
            persistCurrentFrame(for: panel, immediate: true)
        }
    }

    private func clampPanelsToVisibleScreens() {
        if let expanded = expandedCardFrameBeforeSpecialMode {
            expandedCardFrameBeforeSpecialMode = clampedCardFrame(
                expanded,
                minSize: Self.minExpandedSize,
                maxSize: Self.maxExpandedSize
            )
        }

        if let mainPanel {
            clampMainPanelToVisibleScreens(mainPanel, display: mainPanel.isVisible)
        }

        if let miniPanel {
            let curCard = cardFrame(from: miniPanel.frame)
            let tab = PinnedRemindersStore.shared.activeTab
            let minSz = tab == .pomodoro
                ? NSSize(width: curCard.width, height: Self.miniPomodoroHeight)
                : Self.minMiniListSize
            let maxSz = tab == .pomodoro
                ? NSSize(width: curCard.width, height: Self.miniPomodoroHeight)
                : Self.maxMiniListSize
            let clamped = clampedCardFrame(curCard, minSize: minSz, maxSize: maxSz, preferredScreen: miniPanel.screen)
            let targetWin = paddedWindowFrame(for: clamped)
            if abs(miniPanel.frame.minX - targetWin.minX) > 1
                || abs(miniPanel.frame.minY - targetWin.minY) > 1
                || abs(miniPanel.frame.width - targetWin.width) > 1
                || abs(miniPanel.frame.height - targetWin.height) > 1 {
                isProgrammaticFrameUpdate = true
                miniPanel.setFrame(targetWin, display: miniPanel.isVisible)
                isProgrammaticFrameUpdate = false
            }
        }
    }

    private func clampedCardFrame(
        _ frame: NSRect,
        minSize: NSSize,
        maxSize: NSSize,
        preferredScreen: NSScreen? = nil
    ) -> NSRect {
        let targetScreen = NSScreen.screens.first { screen in
            screen.visibleFrame.contains(NSPoint(x: frame.midX, y: frame.maxY - 20))
        } ?? preferredScreen ?? NSScreen.main

        let screenFrame = targetScreen?.visibleFrame ?? defaultScreenVisibleFrame()
        let allowedMaxW = min(maxSize.width, max(200, screenFrame.width))
        let allowedMaxH = min(maxSize.height, max(Self.collapsedHeight, screenFrame.height))
        let allowedMinW = min(minSize.width, allowedMaxW)
        let allowedMinH = min(minSize.height, allowedMaxH)

        let width = frame.width.constrainedTo(min: allowedMinW, max: allowedMaxW)
        let height = frame.height.constrainedTo(min: allowedMinH, max: allowedMaxH)

        let originX = frame.minX.constrainedTo(
            min: screenFrame.minX,
            max: max(screenFrame.minX, screenFrame.maxX - width)
        )
        let originY = frame.minY.constrainedTo(
            min: screenFrame.minY,
            max: max(screenFrame.minY, screenFrame.maxY - height)
        )
        return NSRect(x: originX, y: originY, width: width, height: height)
    }

    private func restoredCardFrame() -> NSRect {
        if let saved = UserPreferences.shared.pinnedPanelFrame {
            return clampedCardFrame(saved, minSize: Self.minExpandedSize, maxSize: Self.maxExpandedSize)
        }

        let visibleFrame = defaultScreenVisibleFrame()
        let rawDefault = NSRect(
            x: visibleFrame.maxX - Self.defaultSize.width - Self.defaultScreenInset,
            y: visibleFrame.maxY - Self.defaultSize.height - Self.defaultScreenInset,
            width: Self.defaultSize.width,
            height: Self.defaultSize.height
        )
        return clampedCardFrame(rawDefault, minSize: Self.minExpandedSize, maxSize: Self.maxExpandedSize)
    }

    private func currentVisibleFrame(for panel: NSPanel) -> NSRect {
        panel.screen?.visibleFrame ?? defaultScreenVisibleFrame()
    }

    private func defaultScreenVisibleFrame() -> NSRect {
        if let screen = AppDelegate.shared?.statusBarItem.button?.window?.screen {
            return screen.visibleFrame
        }
        return NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1_440, height: 900)
    }
}
