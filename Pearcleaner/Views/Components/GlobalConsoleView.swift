// Modified for the personal Pear Review build on 2026-12-30.
//
//  GlobalConsoleView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/13/24.
//

import SwiftUI

struct GlobalConsoleView: View {
    @ObservedObject var log: ConsoleLog
    @Binding var preferredHeight: Double
    let limit: Double
    @GestureState private var dragStart: Double?

    private var height: Double { WindowLayout.visibleConsole(preferredHeight, limit: limit) }

    private func resize(to value: Double) {
        let next = WindowLayout.resizeConsole(preferredHeight, to: value, limit: limit)
        if next != preferredHeight { preferredHeight = next }
    }

    private var lineCountText: LocalizedStringKey {
        if log.hasEarlierLines { return "Last \(log.lineCount) lines" }
        if log.lineCount == 1 { return "1 line" }
        return "\(log.lineCount) lines"
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text("Console").font(.headline)
                        if log.lineCount > 0 {
                            Text(lineCountText).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    Text("Console").font(.headline)
                        .accessibilityValue(Text(lineCountText))
                }
                Spacer(minLength: 0)
                if WindowLayout.canResizeConsole(limit: limit) {
                    resizeHandle
                    Spacer(minLength: 0)
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(log.output, forType: .string)
                } label: {
                    Label("Copy console output to clipboard", systemImage: "doc.on.doc")
                }
                .help("Copy console output to clipboard")
                .disabled(log.lineCount == 0)

                Button { log.clear() } label: {
                    Label("Clear console output", systemImage: "trash")
                }
                .help("Clear console output")
                .disabled(log.lineCount == 0)

                Button { GlobalConsoleManager.shared.showConsole = false } label: {
                    Label("Close Console", systemImage: "xmark")
                }
                .accessibilityIdentifier("close-console")
                .help("Close Console")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(.bar)

            ScrollViewReader { proxy in
                ScrollView {
                    Text(verbatim: log.output)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    Color.clear.frame(height: 1).id("consoleBottom")
                }
                .onChange(of: log.revision) { _ in proxy.scrollTo("consoleBottom", anchor: .bottom) }
                .onAppear { proxy.scrollTo("consoleBottom", anchor: .bottom) }
            }
        }
        .frame(height: height)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var resizeHandle: some View {
        Capsule()
            .fill(.secondary)
            .frame(width: 30, height: 3)
            .padding(6)
            .contentShape(Rectangle())
            .contextMenu {
                Button("Reset Size") { preferredHeight = ConsoleState.default.height }
            }
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .updating($dragStart) { _, start, _ in
                        if start == nil { start = height }
                    }
                    .onChanged { value in
                        resize(to: (dragStart ?? height) - value.translation.height)
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Console height")
            .accessibilityValue(Text(height, format: .number.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: resize(to: height + 20)
                case .decrement: resize(to: height - 20)
                @unknown default: break
                }
            }
    }
}
