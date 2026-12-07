import SwiftUI

/// Dec 2 — "I want to be able to search on the map for a place."
///
/// The map's own search bar went to trips and only trips, which is a strange
/// thing for the one control on a screen covered in places. This is the other
/// half: type a name and jump to the pin.
///
/// Deliberately local. Every place on the map is already in hand — the map
/// fetched them to draw the pins — so this filters the array it is given and
/// answers on the keystroke. Nothing is searched that is not already on the
/// map, which is also the honest promise: this finds your Rex, not Google's
/// idea of every restaurant in London. Adding somewhere new is what the +
/// button and long-press-to-drop-a-pin are for.
struct MapPlaceSearchView: View {
    let places: [MapPlace]
    /// Handed the chosen place. The map recentres on it and rings its pin.
    var onSelect: (MapPlace) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var typing: Bool

    private var filtered: [MapPlace] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else {
            // Alphabetical rather than whatever order the fetch returned, so
            // an empty box is a browsable list rather than a shuffled one.
            return places.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
        // Title first, then everything else that might be how somebody
        // remembers a place: its area, its street, what kind of thing it is.
        let haystacks = places.map { place -> (MapPlace, String, Bool) in
            let title = place.title.lowercased()
            let rest = [place.genre, place.subtitle, place.address]
                .compactMap { $0 }.joined(separator: " ").lowercased()
            return (place, title + " " + rest, title.contains(q))
        }
        return haystacks
            .filter { $0.1.contains(q) }
            .sorted { lhs, rhs in
                if lhs.2 != rhs.2 { return lhs.2 }
                return lhs.0.title.localizedCaseInsensitiveCompare(rhs.0.title) == .orderedAscending
            }
            .map(\.0)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: RexSpacing.sm) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(RexColor.mutedForeground)
                    TextField("Search your places", text: $query)
                        .font(RexFont.text(15))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($typing)
                        .submitLabel(.search)
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(RexColor.mutedForeground)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear")
                    }
                }
                .padding(.horizontal, RexSpacing.md)
                .padding(.vertical, 10)
                .background(RexColor.card)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(RexColor.border, lineWidth: 1))
                .padding(.horizontal, RexSpacing.page)
                .padding(.bottom, RexSpacing.md)

                if filtered.isEmpty {
                    VStack(spacing: 6) {
                        Text("Nothing on the map matches that.")
                            .font(RexFont.text(14, weight: .medium))
                        Text("Only places you and your friends have Rex'd are here.")
                            .font(RexFont.text(13))
                            .foregroundStyle(RexColor.mutedForeground)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, RexSpacing.page)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(filtered) { place in
                        Button {
                            onSelect(place)
                            dismiss()
                        } label: {
                            HStack(spacing: RexSpacing.md) {
                                // The same mark the pin carries, so the row
                                // and the thing you are about to jump to look
                                // like each other.
                                Image(systemName: rexSubcategorySymbol(
                                    genre: place.genre, type: place.type
                                ))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(rexSubcategoryColor(
                                    genre: place.genre, type: place.type
                                ))
                                .frame(width: 22)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(place.title)
                                        .font(RexFont.text(15, weight: .semibold))
                                        .foregroundStyle(RexColor.foreground)
                                        .lineLimit(1)
                                    if let line = subtitle(for: place) {
                                        Text(line)
                                            .font(RexFont.text(12))
                                            .foregroundStyle(RexColor.mutedForeground)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(RexColor.background)
                    }
                    .listStyle(.plain)
                    .scrollDismissesKeyboard(.immediately)
                }
            }
            .padding(.top, RexSpacing.md)
            .background(RexColor.background.ignoresSafeArea())
            .navigationTitle("Find a place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .tint(RexColor.primary)
        .onAppear { typing = true }
    }

    /// What kind of thing it is and roughly where, which between them are how
    /// people describe a place they are trying to find again.
    private func subtitle(for place: MapPlace) -> String? {
        var parts: [String] = []
        if let genre = place.genre?.trimmingCharacters(in: .whitespaces), !genre.isEmpty {
            parts.append(genre)
        }
        if let address = place.address?.trimmingCharacters(in: .whitespaces), !address.isEmpty {
            // The town, not the whole postal address — these rows are one
            // line and the house number is never what you searched for.
            let pieces = address.components(separatedBy: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if pieces.count >= 2 { parts.append(pieces[pieces.count - 2]) }
            else if let first = pieces.first { parts.append(first) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
