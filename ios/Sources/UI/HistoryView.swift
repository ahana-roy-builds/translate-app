import SwiftUI
import UIKit

struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    @ObservedObject var settings: SettingsStore
    let openConversation: (ConversationRecord) -> Void

    var body: some View {
        Group {
            if !settings.value.saveHistoryOnDevice {
                ContentUnavailableView(
                    "History is off",
                    systemImage: "clock.badge.xmark",
                    description: Text(
                        "Turn on on-device history in Settings. Saved history stays on this iPhone. Audio is never saved."
                    )
                )
            } else if store.isLoading && store.conversations.isEmpty {
                ProgressView("Loading private history...")
            } else if let error = store.errorMessage, store.conversations.isEmpty {
                ContentUnavailableView {
                    Label(
                        "History unavailable",
                        systemImage: "exclamationmark.triangle"
                    )
                } description: {
                    Text(error)
                } actions: {
                    Button("Try again") {
                        Task {
                            await store.load(
                                enabled: settings.value.saveHistoryOnDevice
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("history.retry")
                }
            } else if store.conversations.isEmpty {
                ContentUnavailableView(
                    "No saved conversations",
                    systemImage: "clock",
                    description: Text("Your conversations appear here after the first translated turn.")
                )
            } else {
                historyList
            }
        }
        .navigationTitle("History")
        .task { await store.load(enabled: settings.value.saveHistoryOnDevice) }
        .tint(TranslatorTheme.accent)
    }

    private var historyList: some View {
        List {
            if let error = store.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            ForEach(store.conversations) { conversation in
                Button {
                    openConversation(conversation)
                } label: {
                    HistoryRow(conversation: conversation)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("history.row.\(conversation.id.uuidString)")
                .accessibilityHint("Opens the conversation with listening paused")
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = HistoryStore.exportText(conversation)
                    } label: {
                        Label("Copy conversation", systemImage: "doc.on.doc")
                    }
                    ShareLink(item: HistoryStore.exportText(conversation)) {
                        Label("Export to Notes…", systemImage: "note.text")
                    }
                }
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        Task { await store.delete(conversation) }
                    }
                }
            }

            if store.hasMore {
                Button {
                    Task {
                        await store.loadMore(
                            enabled: settings.value.saveHistoryOnDevice
                        )
                    }
                } label: {
                    if store.isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Load more").frame(maxWidth: .infinity)
                    }
                }
                .disabled(store.isLoading)
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier("history.list")
        .refreshable {
            await store.load(enabled: settings.value.saveHistoryOnDevice)
        }
    }
}

private struct HistoryRow: View {
    let conversation: ConversationRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if conversation.pairedConversation == true {
                Label("Connected phones", systemImage: "iphone.gen3.radiowaves.left.and.right")
                    .font(.caption).foregroundStyle(TranslatorTheme.accent)
            }
            Text(conversation.title)
                .font(.headline)

            if let latest = conversation.turns.last {
                Text(verbatim: latest.sourceText)
                    .font(.subheadline)
                    .lineLimit(1)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    updatedLabel
                    turnCountLabel
                }
                VStack(alignment: .leading, spacing: 4) {
                    updatedLabel
                    turnCountLabel
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    private var updatedLabel: some View {
        Label {
            Text(conversation.updatedAt, format: .dateTime.month(.abbreviated).day().year().hour().minute())
        } icon: {
            Image(systemName: "clock")
        }
    }

    private var turnCountLabel: some View {
        Label(
            "\(conversation.turns.count) \(conversation.turns.count == 1 ? "turn" : "turns")",
            systemImage: "text.bubble"
        )
    }
}
