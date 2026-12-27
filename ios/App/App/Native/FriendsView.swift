import SwiftUI

/// v1 scope: search + send request, incoming/outgoing requests, friends list.
/// Skips suggested-friends ranking (a server function, different RPC path than the plain
/// Supabase REST this client speaks), top-friends starring, groups, and invite-sharing.
struct FriendsView: View {
    @State private var friendships: [Friendship] = []
    @State private var profilesById: [String: RexProfileDetail] = [:]
    @State private var isLoading = true
    @State private var errorMessage: String?

    @State private var searchQuery = ""
    @State private var searchResults: [RexProfileDetail] = []
    @State private var isSearching = false
    @State private var pendingActionIds = Set<String>()
    /// Friends-of-friends, ranked by mutual count. Filtered against
    /// `alreadyConnected` rather than removed on send — that way a
    /// successful request just naturally drops out once `load()` refreshes
    /// friendships, no separate bookkeeping needed.
    @State private var suggested: [SuggestedFriend] = []
    /// Sept 14 — search used to swallow its own failure and show nothing,
    /// which is how a missing database function went unnoticed from July
    /// to September. It says what happened now.
    @State private var searchMessage: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var showingContacts = false
    /// Dec 27 — "please could we hide the list of suggested friends unless
    /// you click through a link that says suggested friends". The list is
    /// friends-of-friends, so it can run long and it pushed your actual
    /// friends, and any pending requests, below the fold. Collapsed by
    /// default now; the count is on the link so it is still worth a tap.
    @State private var showingSuggested = false

    private var myId: String? { RexAPI.shared.currentUserId }

    private var incoming: [Friendship] {
        friendships.filter { $0.addressee_id == myId && $0.status == "pending" }
    }
    private var outgoing: [Friendship] {
        friendships.filter { $0.requester_id == myId && $0.status == "pending" }
    }
    /// Nov 19 — "make the friends list alphabetical and complete."
    ///
    /// It had no sort at all, so the order was whatever PostgREST returned,
    /// which is the order rows happen to sit in the table. Fine at four
    /// friends and unusable at forty, because the only way to find somebody
    /// is to read every row.
    private var accepted: [Friendship] {
        friendships
            .filter { $0.status == "accepted" }
            .sorted { sortKey(for: $0) < sortKey(for: $1) }
    }

    private func otherId(_ f: Friendship) -> String {
        f.requester_id == myId ? f.addressee_id : f.requester_id
    }

    private func otherProfile(_ f: Friendship) -> RexProfileDetail? {
        profilesById[otherId(f)]
    }

    /// Sorted on the name the row actually shows, folded so that case and
    /// accents don't split the list: without this "ángela" files after "Zoe"
    /// and "alex" after "Zoe" too, which reads as no sort at all.
    ///
    /// Anyone whose profile would not resolve sorts last rather than first —
    /// they still appear (see the .friend row), but an unnamed row at the top
    /// of the list looks like the screen is broken.
    private func sortKey(for f: Friendship) -> String {
        let profile = otherProfile(f)
        let shown = profile?.display_name ?? profile?.username ?? ""
        guard !shown.isEmpty else { return "\u{10FFFF}" }
        return shown.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: .current
        )
    }

    private func alreadyConnected(_ profileId: String) -> Bool {
        friendships.contains { $0.requester_id == profileId || $0.addressee_id == profileId }
    }

    var body: some View {
        ScrollView {
            TopRexxersView()
                .padding(.horizontal, RexSpacing.page)
                .padding(.top, RexSpacing.sm)
            if isLoading {
                // Oct 14 — "this is the weird bar on my loading screen. I was trying
                // to load my profile."
                //
                // A ScrollView takes its content's width, and a bare
                // ProgressView is about twenty points wide. The page's
                // background is painted behind that content and told to ignore
                // the safe area, so while the only thing on the page was a
                // spinner it painted a narrow strip the full height of the
                // screen instead of the whole page — the bar, sitting right
                // behind the spinner, in every pushed screen that loads this
                // way.
                //
                // Filling the width is also just what a loading state should
                // do: hold the space the content is about to occupy.
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
            } else if let errorMessage {
                errorState(errorMessage)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    // Oct 19 — search first is right once you know people on
                    // Rex and wrong before you do: it needs a username, and
                    // on day one you don't have anybody's. So when you have
                    // no friends yet, contacts and the invite link come
                    // first and search sits under them. This is also the
                    // order the onboarding find-friends step inherits, which
                    // is where it matters most.
                    if accepted.isEmpty { findFriendsCard }
                    searchSection
                    if let searchMessage {
                        Text(searchMessage)
                            .font(.system(size: 13))
                            .foregroundStyle(RexColor.mutedForeground)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 16)
                    }
                    if !searchResults.isEmpty { searchResultsSection }
                    if !accepted.isEmpty { findFriendsCard }
                    let suggestedVisible = suggested.filter { !alreadyConnected($0.id) }
                    if !suggestedVisible.isEmpty {
                        suggestedLink(count: suggestedVisible.count)
                        if showingSuggested {
                            // The rows without section()'s own header — the
                            // link above is already the heading, and two of
                            // them in a row read as two sections.
                            VStack(spacing: 8) {
                                ForEach(suggestedVisible.map { Row.suggested($0) }) { rowView($0) }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 16)
                        }
                    }
                    if !incoming.isEmpty { section("Requests for you", rows: incoming.map { .request($0) }) }
                    if !outgoing.isEmpty { section("Pending", rows: outgoing.map { .pending($0) }) }
                    section("Your friends\(accepted.isEmpty ? "" : " (\(accepted.count))")", rows: accepted.map { .friend($0) }, emptyText: "No friends yet. Search above, check your contacts, or open a friend\u{2019}s profile to see who they know.")
                }
            }
        }
        .background(RexColor.background.ignoresSafeArea())
        .navigationTitle("Friends")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showingContacts) { ContactsFriendFinderView() }
        .rexDismissableKeyboard()
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        do {
            let fetched = try await RexAPI.shared.fetchFriendships()
            friendships = fetched
            let ids = Set(fetched.flatMap { [$0.requester_id, $0.addressee_id] })
            let profiles = try await RexAPI.shared.fetchProfiles(ids: Array(ids))
            profilesById = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
        } catch {
            errorMessage = error.localizedDescription
        }
        // Best-effort: needs migration 20260815151101 run first, and
        // shouldn't block the rest of the screen if it 404s before then.
        suggested = (try? await RexAPI.shared.fetchSuggestedFriends()) ?? []
        isLoading = false
    }

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                // Sept 14 — names as well as usernames (the database has
                // matched both since August; the placeholder never said so),
                // and results as you type rather than only on the button.
                TextField("Search by name or username", text: $searchQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(RexColor.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(RexColor.border, lineWidth: 1))
                    .onSubmit { Task { await search() } }
                    .onChange(of: searchQuery) { _, _ in
                        searchTask?.cancel()
                        searchTask = Task {
                            try? await Task.sleep(nanoseconds: 350_000_000)
                            guard !Task.isCancelled else { return }
                            await search()
                        }
                    }

                Button {
                    Task { await search() }
                } label: {
                    if isSearching {
                        ProgressView().tint(RexColor.primaryForeground)
                    } else {
                        Image(systemName: "magnifyingglass")
                    }
                }
                .frame(width: 48, height: 48)
                .background(RexColor.primary)
                .foregroundStyle(RexColor.primaryForeground)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .padding(16)
        }
    }

    private func search() async {
        let q = searchQuery.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else {
            searchResults = []
            searchMessage = nil
            return
        }
        isSearching = true
        do {
            searchResults = try await RexAPI.shared.searchProfilesByUsername(q)
                .filter { !RexAPI.shared.hiddenUsers.contains($0.id) }
            searchMessage = searchResults.isEmpty
                ? "No one on Rex matches \u{201C}\(q)\u{201D}. Try their name, or check your contacts below."
                : nil
        } catch {
            searchResults = []
            searchMessage = "Search isn\u{2019}t working right now \u{2014} \(error.localizedDescription)"
        }
        isSearching = false
    }

    /// Contacts and invites, for when you don't know anyone's username —
    /// which on day one is everyone's.
    private var findFriendsCard: some View {
        VStack(spacing: 8) {
            Button {
                showingContacts = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.system(size: 22))
                        .foregroundStyle(RexColor.primary)
                        .frame(width: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Find friends from your contacts")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(RexColor.foreground)
                        Text("See who you know that\u{2019}s already on Rex")
                            .font(.system(size: 12))
                            .foregroundStyle(RexColor.mutedForeground)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(RexColor.placeholder)
                }
                .padding(12)
                .background(RexColor.card)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(RexColor.border, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            ShareLink(item: RexInvite.link, message: Text(RexInvite.message)) {
                HStack(spacing: 12) {
                    Image(systemName: "paperplane")
                        .font(.system(size: 20))
                        .foregroundStyle(RexColor.primary)
                        .frame(width: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Invite friends to Rex")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(RexColor.foreground)
                        Text("Send a link by text, WhatsApp or email")
                            .font(.system(size: 12))
                            .foregroundStyle(RexColor.mutedForeground)
                    }
                    Spacer()
                }
                .padding(12)
                .background(RexColor.card)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(RexColor.border, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private var searchResultsSection: some View {
        section("Search results", rows: searchResults.map { .searchResult($0) })
    }

    private enum Row: Identifiable {
        case request(Friendship), pending(Friendship), friend(Friendship), searchResult(RexProfileDetail), suggested(SuggestedFriend)
        var id: String {
            switch self {
            case .request(let f), .pending(let f), .friend(let f): return f.id
            case .searchResult(let p): return "search-\(p.id)"
            case .suggested(let s): return "suggested-\(s.id)"
            }
        }
    }

    @ViewBuilder
    /// Dec 27 — "see who your mutual friends are". A count is a fact about a
    /// stranger; a name is a reason to add them, so the names lead and the
    /// count only finishes the sentence when there are more than will fit.
    ///
    /// Two names in full, then "and N others" — three names is already wider
    /// than the row, which has an avatar on its left and an Add button on its
    /// right. Falls back to the count alone where mutual_names is nil, which
    /// is every row until migration 20261227130000 has been run.
    private func mutualLine(_ s: SuggestedFriend) -> String {
        // Oct 4 — suggestions include active accounts as well as
        // friends-of-friends, so a new account sees somebody rather than an
        // empty screen. Those arrive with no mutuals, and "0 mutual friends"
        // is a worse line than saying nothing — it reads as a reason not to
        // add them.
        guard s.mutual_count > 0 else { return "On Rex" }

        guard let names = s.mutual_names, !names.isEmpty else {
            return s.mutual_count == 1 ? "1 mutual friend" : "\(s.mutual_count) mutual friends"
        }

        switch names.count {
        case 1:
            return "Friends with \(names[0])"
        case 2:
            return "Friends with \(names[0]) and \(names[1])"
        default:
            let rest = names.count - 2
            return "Friends with \(names[0]), \(names[1]) and \(rest) other\(rest == 1 ? "" : "s")"
        }
    }

    /// The link that stands in for the suggested-friends list while it is
    /// collapsed. Sits in the slot the section header used to occupy, so the
    /// page reads the same whether it is open or shut. Not a NavigationLink:
    /// the rows have Add buttons on them, and pushing a screen to tap one and
    /// come back is more work than opening it in place.
    private func suggestedLink(count: Int) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { showingSuggested.toggle() }
        } label: {
            HStack(spacing: 6) {
                Text("Suggested friends (\(count))".uppercased())
                    .font(.system(size: 11, weight: .semibold))
                Image(systemName: showingSuggested ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(RexColor.mutedForeground)
            .padding(.horizontal, 16)
            // The tap target, rather than a minHeight on the glyph — that is
            // what made the feed cards too tall in November.
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.bottom, showingSuggested ? 0 : 8)
        .accessibilityLabel("Suggested friends, \(count)")
        .accessibilityHint(showingSuggested ? "Hides the list" : "Shows the list")
    }

    private func section(_ title: String, rows: [Row], emptyText: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(RexColor.mutedForeground)
                .padding(.horizontal, 16)

            if rows.isEmpty, let emptyText {
                Text(emptyText)
                    .font(.system(size: 14))
                    .foregroundStyle(RexColor.mutedForeground)
                    .padding(.horizontal, 16)
            } else {
                VStack(spacing: 8) {
                    ForEach(rows) { row in rowView(row) }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.bottom, 16)
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        switch row {
        case .request(let f):
            if let profile = otherProfile(f) {
                personRow(profile) {
                    HStack(spacing: 6) {
                        Button {
                            Task { await respond(f, accept: true) }
                        } label: {
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold))
                        }
                        .frame(width: 34, height: 34)
                        .background(RexColor.primary)
                        .foregroundStyle(RexColor.primaryForeground)
                        .clipShape(Circle())

                        Button {
                            Task { await respond(f, accept: false) }
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                        }
                        .frame(width: 34, height: 34)
                        .background(RexColor.card)
                        .foregroundStyle(RexColor.foreground)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(RexColor.border, lineWidth: 1))
                    }
                }
            }
        case .pending(let f):
            if let profile = otherProfile(f) {
                personRow(profile) {
                    Text("Waiting…").font(.system(size: 12)).foregroundStyle(RexColor.mutedForeground)
                }
            }
        case .friend(let f):
            // Nov 19 — the other half of "complete". This was
            // `if let profile = otherProfile(f)` with no else, so a friend
            // whose profile would not resolve rendered nothing at all and
            // vanished from the list. The header counts friendships, so the
            // number stayed right while the rows went missing — which is
            // exactly how you notice a list is incomplete without being able
            // to say who is absent.
            //
            // fetchProfiles already falls back to profile_basics for anyone
            // the profiles table withholds, so this should be rare. It is the
            // last resort, and a named gap beats a silent one.
            if let profile = otherProfile(f) {
                personRow(profile) { EmptyView() }
            } else {
                personRow(
                    RexProfileDetail(
                        id: otherId(f),
                        username: "",
                        display_name: "Someone on Rex",
                        avatar_url: nil
                    ),
                    subtitle: "Couldn\u{2019}t load this profile"
                ) { EmptyView() }
            }
        case .searchResult(let profile):
            personRow(profile) {
                let connected = alreadyConnected(profile.id)
                let pending = pendingActionIds.contains(profile.id)
                Button {
                    Task { await sendRequest(profile.id) }
                } label: {
                    if pending {
                        ProgressView()
                    } else {
                        Text(connected ? "Sent" : "Add")
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(connected ? RexColor.card : RexColor.primary)
                .foregroundStyle(connected ? RexColor.foreground : RexColor.primaryForeground)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(RexColor.border, lineWidth: connected ? 1 : 0))
                .disabled(connected || pending)
            }
        case .suggested(let s):
            let profile = RexProfileDetail(id: s.id, username: s.username, display_name: s.display_name, avatar_url: s.avatar_url)
            personRow(
                profile,
                // Oct 4 — suggestions now include active accounts as well as
                // friends-of-friends, so a new account sees somebody rather
                // than an empty screen. Those arrive with no mutuals, and
                // "0 mutual friends" is a worse line than saying nothing —
                // it reads as a reason not to add them.
                subtitle: mutualLine(s)
            ) {
                let pending = pendingActionIds.contains(profile.id)
                Button {
                    Task { await sendRequest(profile.id) }
                } label: {
                    if pending {
                        ProgressView()
                    } else {
                        Text("Add").font(.system(size: 13, weight: .semibold))
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(RexColor.primary)
                .foregroundStyle(RexColor.primaryForeground)
                .clipShape(Capsule())
                .disabled(pending)
            }
        }
    }

    @ViewBuilder
    private func personRow<Trailing: View>(
        _ profile: RexProfileDetail,
        subtitle: String? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 12) {
            // The name and photo open their profile; the trailing action
            // (accept/reject/add) stays its own tap target outside the link.
            NavigationLink(value: UserProfileRoute(
                userId: profile.id,
                name: profile.display_name ?? profile.username
            )) {
                HStack(spacing: 12) {
                    UserAvatarView(
                        url: profile.avatar_url,
                        name: profile.display_name ?? profile.username,
                        size: 40
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(profile.display_name ?? profile.username)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(RexColor.foreground)
                        Text(subtitle ?? "@\(profile.username)").font(.system(size: 12)).foregroundStyle(RexColor.mutedForeground)
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer()
            trailing()
        }
        .padding(12)
        .background(RexColor.card)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(RexColor.border, lineWidth: 1))
    }

    private func sendRequest(_ addresseeId: String) async {
        pendingActionIds.insert(addresseeId)
        do {
            try await RexAPI.shared.sendFriendRequest(addresseeId: addresseeId)
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
        pendingActionIds.remove(addresseeId)
    }

    private func respond(_ f: Friendship, accept: Bool) async {
        do {
            try await RexAPI.shared.respondToFriendRequest(id: f.id, accept: accept)
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle").font(.title).foregroundStyle(RexColor.destructive)
            Text(message).font(.footnote).foregroundStyle(RexColor.mutedForeground).multilineTextAlignment(.center)
            Button("Retry") { Task { await load() } }.font(.footnote.weight(.semibold)).foregroundStyle(RexColor.primary)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
    }
}
