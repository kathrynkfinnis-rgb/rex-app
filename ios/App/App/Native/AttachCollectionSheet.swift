import SwiftUI

/// Dec 27 — "please enable adding collections as a response to a blast".
///
/// The collection half of AttachRexSheet. A blast like "where should we eat in
/// Lisbon?" is answered by a list of eight places, and replying with eight
/// separate Rexes is both more work and a worse answer than pointing at the
/// collection you already keep.
///
/// Deliberately simpler than AttachRexSheet: your own collections are a short
/// list you know by name, so there is no search field. If someone turns out to
/// have forty of them, that is when this gets one.
struct AttachCollectionSheet: View {
    var onPick: (RexList) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var lists: [RexList] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    VStack(spacing: RexSpacing.sm) {
                        Text("Couldn\u{2019}t load your collections")
                            .font(RexFont.text(15, weight: .semibold))
                        Text(errorMessage)
                            .font(RexFont.text(13))
                            .foregroundStyle(RexColor.mutedForeground)
                            .multilineTextAlignment(.center)
                    }
                    .padding(RexSpacing.page)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if lists.isEmpty {
                    Text("You haven\u{2019}t made a collection yet.")
                        .font(RexFont.text(14))
                        .foregroundStyle(RexColor.mutedForeground)
                        .padding(RexSpacing.page)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(lists) { list in
                                Button {
                                    onPick(list)
                                    dismiss()
                                } label: {
                                    row(list)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(RexSpacing.page)
                    }
                }
            }
            .background(RexColor.background.ignoresSafeArea())
            .navigationTitle("Attach a collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task { await load() }
    }

    private func row(_ list: RexList) -> some View {
        HStack(spacing: RexSpacing.sm) {
            Text(list.emoji ?? "\u{1F4D2}")
                .font(.system(size: 20))
            VStack(alignment: .leading, spacing: 2) {
                Text(list.name)
                    .font(RexFont.text(15, weight: .medium))
                    .foregroundStyle(RexColor.foreground)
                    .lineLimit(1)
                // Whoever reads the blast can only open a collection their own
                // access allows, so say which one this is before it is sent
                // rather than letting it resolve to nothing at the other end.
                if let note = visibilityNote(list.visibility) {
                    Text(note)
                        .font(RexFont.text(12))
                        .foregroundStyle(RexColor.mutedForeground)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(RexColor.mutedForeground)
        }
        .padding(RexSpacing.md)
        .background(RexColor.card)
        .clipShape(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous)
                .stroke(RexColor.border, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }

    /// Draft collections are the one case worth warning about: attaching one
    /// sends a card that nobody but you can open.
    private func visibilityNote(_ visibility: String?) -> String? {
        switch visibility {
        case "draft": return "Only you can see this one \u{2014} share it to let others open it"
        case "friends": return "Friends can see this"
        case "public": return "Anyone with the link can see this"
        default: return nil
        }
    }

    private func load() async {
        isLoading = true
        do {
            lists = try await RexAPI.shared.fetchLists()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
