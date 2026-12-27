import SwiftUI

/// Dec 27 — "suggest another way to share collections with friends", and
/// the answer chosen: send it to one named person, inside Rex.
///
/// What existed before this was a visibility enum, which is a standing rule
/// about who may look, and an iOS share sheet, which hands out a link and
/// leaves the app. Neither is addressed to anybody. This is.
///
/// It sends a pointer, not a copy: Phoebe sees the collection as it is now
/// and as it changes. A collection like "HOT Central London Restaurants" is
/// a living thing, and a copy is a snapshot that goes stale the next day.
struct SendCollectionSheet: View {
    let listId: String
    let listName: String
    /// Called with how many people it went to, so the caller can say so.
    var onSent: (Int) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss

    @State private var friends: [FoundPerson] = []
    @State private var chosen: Set<String> = []
    @State private var note = ""
    @State private var search = ""
    @State private var isLoading = true
    @State private var isSending = false
    @State private var errorMessage: String?

    private var shown: [FoundPerson] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return friends }
        return friends.filter {
            $0.name.lowercased().contains(q) || $0.username.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if friends.isEmpty {
                    // Not an error, and not worth an error's styling: a new
                    // account has nobody to send to yet.
                    VStack(spacing: RexSpacing.sm) {
                        Text("No friends yet")
                            .font(RexFont.display(17, weight: .semibold))
                        Text("Once you've added friends on Rex, you can send them a collection.")
                            .font(RexFont.text(14))
                            .foregroundStyle(RexColor.mutedForeground)
                            .multilineTextAlignment(.center)
                    }
                    .padding(RexSpacing.lg)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    list
                }
            }
            .navigationTitle("Send \(listName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSending ? "Sending…" : "Send") {
                        Task { await send() }
                    }
                    .disabled(chosen.isEmpty || isSending)
                }
            }
            .task { await load() }
        }
    }

    private var list: some View {
        List {
            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(RexFont.text(13))
                        .foregroundStyle(RexColor.destructive)
                }
            }

            Section {
                TextField("Say something about it (optional)", text: $note, axis: .vertical)
                    .font(RexFont.text(15))
                    .lineLimit(1...4)
            }

            Section {
                ForEach(shown) { friend in
                    Button {
                        // Several at once: sending the same collection to
                        // three people is one errand, not three.
                        if chosen.contains(friend.id) { chosen.remove(friend.id) }
                        else { chosen.insert(friend.id) }
                    } label: {
                        HStack(spacing: RexSpacing.sm) {
                            UserAvatarView(url: friend.avatar_url, name: friend.name, size: 34)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(friend.name)
                                    .font(RexFont.text(15, weight: .medium))
                                    .foregroundStyle(RexColor.foreground)
                                Text("@\(friend.username)")
                                    .font(RexFont.text(12))
                                    .foregroundStyle(RexColor.mutedForeground)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: chosen.contains(friend.id) ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 19))
                                .foregroundStyle(chosen.contains(friend.id)
                                                 ? RexColor.primary : RexColor.mutedForeground.opacity(0.45))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text(chosen.isEmpty ? "Who to send it to" : "\(chosen.count) selected")
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $search, prompt: "Search friends")
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        friends = (try? await RexAPI.shared.friendsToSendTo()) ?? []
    }

    private func send() async {
        isSending = true
        errorMessage = nil
        defer { isSending = false }
        var sent = 0
        var failed: [String] = []
        for id in chosen {
            do {
                try await RexAPI.shared.sendList(listId, to: id, note: note)
                sent += 1
            } catch {
                // Named, not counted. "Couldn't send to 2 people" leaves you
                // guessing which two, and whether to try the whole thing again.
                failed.append(friends.first { $0.id == id }?.name ?? "someone")
            }
        }
        if failed.isEmpty {
            onSent(sent)
            dismiss()
        } else {
            // Partial success is reported as such, and the ones that worked
            // are dropped from the selection so Send retries only the rest.
            chosen = Set(chosen.filter { id in
                failed.contains(friends.first { $0.id == id }?.name ?? "someone")
            })
            errorMessage = "Couldn't send to \(failed.joined(separator: ", ")). Tap Send to try again."
        }
    }
}
