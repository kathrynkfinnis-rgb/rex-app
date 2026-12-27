import SwiftUI

/// Dec 27 — what a friend-of-friend pin opens into.
///
/// The place and the rating, and nothing else. Decided with Kathryn:
///
///   * No name and no avatar. That is what "anonymised" means here, and it
///     is enforced upstream — AnonymousMapPlace has no field for a person,
///     and the RPC behind it never selects user_id — so this view could not
///     show one if it tried.
///   * No note. Notes are where people write "went with Mum for her
///     birthday", so showing one would hand back the identity the rest of
///     this withholds.
///
/// What it does offer is a way to act on it: add it to your own want-to-try
/// list. That is the whole point of seeing the pin, and it involves the
/// other person not at all.
struct AnonymousPlaceSheet: View {
    let place: AnonymousMapPlace

    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var saved = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: RexSpacing.md) {
            HStack(alignment: .top, spacing: RexSpacing.sm) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(place.title)
                        .font(RexFont.display(20, weight: .semibold))
                        .foregroundStyle(RexColor.foreground)
                    if let subtitle = place.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(RexFont.text(14))
                            .foregroundStyle(RexColor.mutedForeground)
                    }
                }
                Spacer(minLength: 0)
                if let rating = place.ratingText {
                    HStack(spacing: 3) {
                        Image(systemName: "star.fill").font(.system(size: 12))
                        Text(rating).font(RexFont.text(15, weight: .semibold))
                    }
                    .foregroundStyle(RexColor.primary)
                }
            }

            // The count, never a who. Phrased so one person does not read as
            // a redacted name.
            Label(place.rexerCountSummary, systemImage: "person.2")
                .font(RexFont.text(13))
                .foregroundStyle(RexColor.mutedForeground)

            if let address = place.address, !address.isEmpty {
                Label(address, systemImage: "mappin.and.ellipse")
                    .font(RexFont.text(13))
                    .foregroundStyle(RexColor.mutedForeground)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(RexFont.text(13))
                    .foregroundStyle(RexColor.destructive)
            }

            Spacer(minLength: 0)

            Button {
                Task { await save() }
            } label: {
                HStack {
                    Image(systemName: saved ? "checkmark" : "bookmark")
                    Text(saved ? "On your want-to-try list" : "Want to try")
                }
                .font(RexFont.text(15, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(saved ? RexColor.muted : RexColor.primary)
                .foregroundStyle(saved ? RexColor.mutedForeground : RexColor.primaryForeground)
                .clipShape(RoundedRectangle(cornerRadius: RexRadius.card))
            }
            .disabled(isSaving || saved)
        }
        .padding(RexSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RexColor.background)
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            // Its own source value so these are tellable apart later -
            // whether anonymous pins actually get used is the question this
            // feature will be judged on, and the column already exists.
            _ = try await RexAPI.shared.createWant(itemId: place.item_id, source: "fof_map")
            saved = true
        } catch {
            errorMessage = "Couldn't add that to your list."
        }
    }
}
