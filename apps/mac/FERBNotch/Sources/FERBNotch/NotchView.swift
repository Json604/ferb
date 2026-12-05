import SwiftUI
import UniformTypeIdentifiers
import NotchCore
import FerbKit

struct NotchView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var presentation: NotchPresentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            // The drop place the closed notch grows is the lab's peek: solid black under the camera, not the chat's
            // frost (owner, 2026-12-05: "no way near good looking like in my orignal lab"). Black at once as it grows
            // (the closed notch is black); it fades with the surface's own spring as the place goes.
            NotchSurfaceShape(expansion: presentation.expansion, docked: model.isNotchDocked)
                .fill(Color.black.opacity(showsDropPlace ? 1 : 0))
                .frame(width: presentation.size.width, height: presentation.size.height)
                .offset(x: presentation.surfaceOffset.x, y: presentation.surfaceOffset.y)
                .animation(showsDropPlace || reduceMotion ? nil : Motion.panel, value: showsDropPlace)
                .allowsHitTesting(false)
            NotchSurfaceShape(expansion: presentation.expansion, docked: model.isNotchDocked)
                .fill(Lamp.blue.opacity(model.isDropTarget && model.expanded && !model.showsDropWellOverChat ? 0.1 : 0))   // his blue: what he hands over is his (re.given.drop)
                .frame(width: presentation.size.width, height: presentation.size.height)
                .offset(x: presentation.surfaceOffset.x, y: presentation.surfaceOffset.y)
            VStack(spacing: 0) {
                if case .intro(let line)? = model.compactContent {
                    IntroNarrationView(line: line, cameraSpace: model.isNotchDocked ? model.cutoutHeight : 0,
                                       act: model.introActions, typed: $model.introTyped,
                                       canSkip: model.introSkippable, track: model.introTrack,
                                       voice: model.voiceSignal)
                        .frame(height: presentation.size.height, alignment: .top)
                } else if model.compactContent == .dropWell {
                    // a drag under way anywhere: the place to drop it, under the camera (re.given.drop)
                    // at the place's own 360, not the chat's width: wider, the surface cut its rounded corners off
                    DropWellView(model: model)
                        .padding(.top, model.isNotchDocked ? model.cutoutHeight : 0)
                        .frame(width: model.dropWellSize.width, height: presentation.size.height, alignment: .top)
                } else if model.compactContent == .pulse {
                    Color.clear.frame(height: presentation.size.height)
                } else if case .reminder(let card, let text)? = model.compactContent {
                    // Its buttons (Done; a timer's Stop and Repeat, APP-762) take their own clicks; anywhere else opens
                    // today's chat as before (APP-622, APP-624)
                    ReminderArrivalSurface(card: card, text: text, model: model)
                        .padding(.top, model.isNotchDocked ? model.cutoutHeight : 0)
                        .frame(height: presentation.size.height, alignment: .top)
                        // its words grow out of the notch just after the shape, and fold back into it on Done
                        // (cards.arrival.reminder)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .scale(scale: 0.86, anchor: .top).combined(with: .opacity),
                            removal: .scale(scale: 0.9, anchor: .top).combined(with: .opacity)))
                } else if case .plan(let text)? = model.compactContent {
                    // The acknowledgement, then the plan, six seconds each (APP-1145, APP-624): one line out of the
                    // housing headed by the breathing lamp (re.notch.closed)
                    NotchSays(words: text, working: model.acknowledgement.streaming)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.horizontal, Metric.chatSide)
                        .padding(.vertical, 17)
                        .padding(.top, model.isNotchDocked ? model.cutoutHeight : 0)
                    .frame(height: presentation.size.height)
                    .contentShape(Rectangle())
                    .pointingHand("plan")
                    .onTapGesture { model.expand() }
                    .accessibilityLabel("FERB is planning. Open chat.")
                } else if model.indicatorHeaderAtBottom {
                    bodyContent
                    header
                } else {
                    header
                    bodyContent
                }
            }
            .animation(reduceMotion ? nil : Motion.arrival, value: model.compactReminderCard)
            // Keep the full body mounted without letting its minimum height
            // recenter the header when AppKit trims the canvas after a fold.
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: model.bodyWidth, height: presentation.size.height, alignment: .top)
            .opacity(presentation.expansion)
            .mask(alignment: .top) {
                NotchSurfaceShape(expansion: presentation.expansion, docked: model.isNotchDocked)
                    .frame(width: presentation.size.width, height: presentation.size.height)
            }
            .offset(x: presentation.surfaceOffset.x, y: presentation.surfaceOffset.y)
            .allowsHitTesting(presentation.expansion > 0.001 && model.surfaceVisible)
            .accessibilityHidden(!model.surfaceVisible)
            if model.showsDropWellOverChat {
                // A drag under way with the chat open: the drop place comes forward over it, under the camera, at the
                // height the closed notch grows it (owner: "a crop only box that opens on teh same height no matter
                // wiht ferb chat thign??? it comes forward whenver im dragging???"); the drop is taken by the notch's
                // one drop target (ChatFileDrop) wherever it lands.
                DropWellView(model: model)
                    .padding(.top, model.isNotchDocked ? model.cutoutHeight : 0)
                    .padding(.bottom, Space.m)
                    .frame(width: model.dropWellSize.width, height: model.dropWellSize.height, alignment: .top)
                    .background(.black, in: NotchShape(shoulder: 8, bottom: 20))
                    .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
                    .offset(x: presentation.surfaceOffset.x, y: presentation.surfaceOffset.y)
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .top).combined(with: .opacity))
            }
            if presentation.expansion < 0.001 {
                Button { model.toggle() } label: {
                    Color.clear.frame(width: model.handleWidth, height: model.cutoutHeight)
                        .contentShape(Rectangle())
                }
                .offset(x: presentation.surfaceOffset.x, y: presentation.surfaceOffset.y)
                .buttonStyle(.plain)
                .accessibilityLabel(model.session.phase == .working && !model.isStanding(model.session)
                                    ? "FERB is working. Open activity." : "Open FERB")
            }
        }
        .animation(reduceMotion ? Motion.quick : Motion.panel, value: model.showsDropWellOverChat)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.selectableTextGeneration, model.textRenderGeneration)
        .foregroundStyle(Palette.ink)
        .preferredColorScheme(.dark)
        .ignoresSafeArea()
        .onDrop(of: ChatFileDrop.types, delegate: ChatFileDrop(session: model.drops))
        .onExitCommand {   // APP-889, then the composer's quote (a reply), then the docked question's safe answer
            if !model.closeFileViewer() && !model.closeEnlargedPicture() && !model.dropReplyQuote() && !model.dockEscape() {
                model.collapse(keyboard: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("FERB notch")
    }

    /// The closed notch is the drop place (re.given.drop).
    private var showsDropPlace: Bool { model.compactContent == .dropWell }

    /// The chat body while the notch holds the chat; while the sticky window holds it (APP-745) the notch mounts none.
    @ViewBuilder private var bodyContent: some View {
        if model.chatInWindow {
            Color.clear.frame(height: 0)
        } else {
            notchBody
        }
    }

    private var notchBody: some View {
        ChatBodyView(model: model, animates: presentation.animates)
            .padding(.horizontal, 25)
            .padding(.top, 9)
            .padding(.bottom, 17)
            .frame(height: model.bodyHeight)
            .scaleEffect(reduceMotion ? 1 : 0.975 + 0.025 * presentation.expansion, anchor: .top)
            .blur(radius: reduceMotion ? 0 : 2 * (1 - presentation.expansion))
            .frame(height: model.bodyHeight, alignment: .top)
            .clipped()
            .allowsHitTesting(model.bodyVisible)
            .accessibilityHidden(!model.bodyVisible)
    }

    private var header: some View {
        HStack(spacing: 0) {
            ChatTitle(model: model)
                .frame(width: model.isNotchDocked ? max(0, (model.bodyWidth - model.handleWidth) / 2 - 18) : nil,
                       alignment: .leading)
            Spacer(minLength: 0)
            if model.isNotchDocked {
                // Keep the original camera safe area clear; title and account live in its wings.
                Color.clear.frame(width: model.handleWidth).accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            HStack(spacing: 4) {
                TemporaryChatButton(model: model)       // the temporary chat's icon, beside the profile (top right)
                ProfileMenuButton(model: model).frame(width: 26, height: 26)
            }
            .frame(width: model.isNotchDocked ? max(0, (model.bodyWidth - model.handleWidth) / 2 - 18) : nil,
                   alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .frame(height: max(38, model.cutoutHeight))
    }
}
