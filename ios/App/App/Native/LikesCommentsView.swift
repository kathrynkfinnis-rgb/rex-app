import SwiftUI

/// Like button + comment thread for a single Rex, mirroring the web
/// LikesComments component. Used on the item detail screen, list and trip
/// pages, and the comments sheet the feed's comment icon opens.
struct LikesCommentsView: View {
    let recommendationId: String
    /// Sept 14 — put the cursor in the comment box on arrival. The feed's
    /// comment icon opens this in a sheet, and someone who tapped "comment"
    /// wants to type, not find the box.
    var focusOnAppear: Bool = false
    /// Harness only (-RexCommentHarness). Comments to render instead of
    /// fetching any, so the row's layout can be looked at without a session
    /// — the same reason CardLayoutHarness exists. nil everywhere real.
    var previewComments: [RexComment]? = nil

    /// Wants keep their likes and comments in their own tables
    /// (want_likes / want_comments, 5 Sept) — the synthetic "want-<id>"
    /// recommendation id the feed gives a want says which kind this is.
    private var wantId: String? {
        recommendationId.hasPrefix("want-") ? String(recommendationId.dropFirst("want-".count)) : nil
    }

    @State private var likeCount = 0
    /// Oct 18 — whoever was tapped in a comment, once their username has
    /// been resolved to a profile. A sheet rather than a push: this view is
    /// presented from several places, some with a navigation stack of their
    /// own and some without, and a sheet works the same in all of them.
    @State private var mentionedProfile: UserProfileRoute?
    @State private var mentionLookupFailed = false
    @State private var likedByMe = false
    @State private var comments: [RexComment] = []
    @State private var draft = ""
    @State private var isPosting = false
    @State private var isLoading = true
    @FocusState private var draftFocused: Bool
    /// Oct 14 — "don't need the comment box — can just open when you press
    /// the comment icon."
    ///
    /// The item page draws one of these per friend's take, so a page with
    /// four takes on it had four empty "Add a comment…" boxes down it,
    /// asking four times. The box is a reply to a tap now, not furniture.
    @State private var isComposing = false
    /// Phoebe, 17 Sept: "Can edit or delete comments". Only your own —
    /// the id of the one being edited, and the text as it's being changed.
    @State private var editingId: String?
    @State private var editDraft = ""
    @State private var pendingDelete: RexComment?
    @FocusState private var editFocused: Bool
    /// Sept 28 — "@-tagging people in comments". The server has notified on
    /// @username since July; this is the half that lets you write one without
    /// knowing the spelling by heart.
    @State private var friends: [RexProfileDetail] = []
    /// Oct 5 — the comment being replied to, if any.
    @State private var replyingTo: RexComment?

    /// Comments in reading order: each top-level comment followed by its
    /// replies, oldest first. A reply whose parent has since been deleted is
    /// kept rather than hidden — losing somebody's words because the comment
    /// above them went is worse than a slightly orphaned line.
    private var threadedComments: [RexComment] {
        let replies = Dictionary(grouping: comments.filter { $0.parent_id != nil }) { $0.parent_id! }
        let known = Set(comments.map(\.id))
        var out: [RexComment] = []
        for comment in comments {
            let isOrphan = comment.parent_id.map { !known.contains($0) } ?? false
            guard comment.parent_id == nil || isOrphan else { continue }
            out.append(comment)
            out.append(contentsOf: replies[comment.id] ?? [])
        }
        return out
    }
    /// Oct 3 — who liked this, behind the count.
    @State private var showingLikers = false
    @State private var likers: [RexProfileDetail] = []
    @State private var isLoadingLikers = false

    var body: some View {
        VStack(alignment: .leading, spacing: RexSpacing.md) {
            HStack(spacing: RexSpacing.xl) {
                Button {
                    Task { await toggleLike() }
                } label: {
                    Image(systemName: likedByMe ? "heart.fill" : "heart")
                        .font(.system(size: 17))
                        .foregroundStyle(likedByMe ? RexColor.destructive : RexColor.mutedForeground)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // Oct 3 — "You can't see who liked a post", twice. The heart
                // toggles your own like; the number beside it now opens the
                // list of who, which is the part people were asking for. Two
                // targets rather than one so tapping the count can't
                // accidentally unlike the post.
                if likeCount > 0 {
                    Button {
                        showingLikers = true
                    } label: {
                        Text("\(likeCount)")
                            .font(RexFont.text(14, weight: .medium))
                            .foregroundStyle(RexColor.mutedForeground)
                            .underline()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("See who liked this")
                    .padding(.leading, -RexSpacing.md)
                }

                // #130 — this had no action at all, unlike the like button
                // right next to it: "Clicking on 'comment' isn't
                // registering so I can't comment on the Rex."
                //
                // Oct 14 — and now it is what puts the box on screen, rather
                // than focusing a box that was always there.
                Button {
                    openComposer()
                } label: {
                    HStack(spacing: RexSpacing.sm) {
                        Image(systemName: "bubble.left")
                            .font(.system(size: 16))
                            .foregroundStyle(RexColor.mutedForeground)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        if !comments.isEmpty {
                            Text("\(comments.count)")
                                .font(RexFont.text(14, weight: .medium))
                                .foregroundStyle(RexColor.mutedForeground)
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer()
            }

            if !comments.isEmpty {
                VStack(alignment: .leading, spacing: RexSpacing.md) {
                    // Oct 5 — "enable replies to comments (like in
                    // Instagram)." Threaded one level: every reply sits under
                    // the comment it answers, and a reply to a reply joins the
                    // same group rather than indenting again.
                    ForEach(threadedComments) { comment in
                        commentRow(comment)
                    }
                }
            }
            // Oct 14 — "don't need to say 'no comments yet be the first'."
            // A Rex nobody has commented on now says nothing about it; the
            // bubble in the row above is the way in, and it's enough.

            if isComposing {
                composer
            }
        }
        .task {
            await load()
            friends = (try? await RexAPI.shared.fetchAcceptedFriendProfiles()) ?? []
            // Focus set while a sheet is still animating in is dropped, so
            // wait for it to settle first.
            if focusOnAppear {
                try? await Task.sleep(nanoseconds: 450_000_000)
                isComposing = true
                draftFocused = true
            }
        }
        .confirmationDialog(
            "Delete this comment?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let comment = pendingDelete {
                    pendingDelete = nil
                    Task { await delete(comment) }
                }
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        }
        .sheet(isPresented: $showingLikers) {
            likersSheet
        }
        .sheet(item: $mentionedProfile) { route in
            NavigationStack { UserProfileView(route: route) }
                .tint(RexColor.primary)
        }
        .alert("Couldn't open that", isPresented: $mentionLookupFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("That username doesn't match anyone you can see.")
        }
    }

    /// Turns a tapped `@name` into the person behind it.
    ///
    /// A mention is only text — the trigger that notifies someone matches the
    /// same pattern, but nothing stores which profile it meant, so this looks
    /// it up on the way. A name that resolves to nobody visible says so
    /// rather than doing nothing, because a tap that silently fails is how
    /// the highlighted-but-dead version felt in the first place.
    private func openMention(_ username: String) async {
        guard let id = await RexAPI.shared.profileId(forUsername: username) else {
            mentionLookupFailed = true
            return
        }
        mentionedProfile = UserProfileRoute(userId: id, name: username)
    }

    /// Opens the box and puts the cursor in it. One place, because the comment
    /// icon, the "be the first" line and every Reply button all do this.
    private func openComposer() {
        isComposing = true
        draftFocused = true
    }

    /// Once the comment is posted it's in the thread, so the box has done its
    /// job and goes away again. Only on success — a failed post keeps the box
    /// and what you typed in it.
    private func closeComposer() {
        draftFocused = false
        isComposing = false
    }

    @ViewBuilder
    private var composer: some View {
        VStack(alignment: .leading, spacing: RexSpacing.md) {
            if let query = MentionDraft.inProgress(in: draft), !friends.isEmpty {
                MentionPicker(query: query, friends: friends) { friend in
                    draft = MentionDraft.complete(draft, with: friend.username)
                }
            }

            if let replyingTo {
                HStack(spacing: 6) {
                    Image(systemName: "arrowshape.turn.up.left.fill").font(.system(size: 10))
                    Text("Replying to \(replyingTo.profiles?.display_name ?? replyingTo.profiles?.username ?? "someone")")
                        .font(RexFont.text(11.5))
                    Spacer(minLength: 0)
                    Button { self.replyingTo = nil } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 13))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(RexColor.mutedForeground)
            }

            HStack(spacing: RexSpacing.sm) {
                // Oct 4 — "when you comment need to expand the comment bubble
                // down not across." It was a single-line field with a fixed
                // 42pt height, so a comment longer than the box scrolled
                // sideways under the cursor and you could only ever see the
                // tail of what you'd written.
                TextField("Add a comment…", text: $draft, axis: .vertical)
                    .font(RexFont.text(14))
                    .focused($draftFocused)
                    .lineLimit(1...6)
                    .submitLabel(.send)
                    .onSubmit { Task { await post() } }
                    .padding(.horizontal, RexSpacing.md)
                    .padding(.vertical, 11)
                    .frame(minHeight: 42)
                    .background(RexColor.card)
                    .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                            .stroke(RexColor.border, lineWidth: 1)
                    )
                    // Oct 5 — "what is this? Two floating 'domes'." Two Done
                    // buttons above the keyboard.
                    //
                    // This view carried its own keyboard toolbar so the
                    // keyboard couldn't sit over the Post button. But the item
                    // page draws one of these per friend's take, and SwiftUI
                    // collects keyboard toolbars from every view in the
                    // hierarchy — so two takes meant two Done buttons, three
                    // meant three. The screens that host this apply
                    // rexDismissableKeyboard() once instead, which is the same
                    // button in the same place and only ever one of it.

                Button {
                    Task { await post() }
                } label: {
                    if isPosting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(
                                draft.trimmingCharacters(in: .whitespaces).isEmpty
                                    ? RexColor.disabled : RexColor.primary
                            )
                    }
                }
                .buttonStyle(.plain)
                .disabled(isPosting || draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    @ViewBuilder
    private var likersSheet: some View {
            NavigationStack {
                Group {
                    if isLoadingLikers && likers.isEmpty {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if likers.isEmpty {
                        Text("Nobody yet.")
                            .font(RexFont.text(14))
                            .foregroundStyle(RexColor.mutedForeground)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(likers) { profile in
                                    NavigationLink(value: UserProfileRoute(
                                        userId: profile.id,
                                        name: profile.display_name ?? profile.username
                                    )) {
                                        HStack(spacing: RexSpacing.md) {
                                            UserAvatarView(
                                                url: profile.avatar_url,
                                                name: profile.display_name ?? profile.username,
                                                size: 40
                                            )
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(profile.display_name ?? profile.username)
                                                    .font(RexFont.text(15, weight: .medium))
                                                    .foregroundStyle(RexColor.foreground)
                                                Text("@\(profile.username)")
                                                    .font(RexFont.text(12))
                                                    .foregroundStyle(RexColor.mutedForeground)
                                            }
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(RexColor.mutedForeground)
                                        }
                                        .padding(.horizontal, RexSpacing.page)
                                        .padding(.vertical, RexSpacing.sm + 2)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, RexSpacing.sm)
                        }
                    }
                }
                .background(RexColor.background.ignoresSafeArea())
                .navigationTitle(likeCount == 1 ? "1 like" : "\(likeCount) likes")
                .navigationBarTitleDisplayMode(.inline)
                .rexProfileDestinations()
            }
            .presentationDetents([.medium, .large])
            .tint(RexColor.primary)
            .task {
                isLoadingLikers = true
                likers = (try? await RexAPI.shared.fetchLikers(recommendationId: recommendationId)) ?? []
                isLoadingLikers = false
            }
    }

    private func load() async {
        if let previewComments {
            comments = previewComments
            isLoading = false
            return
        }
        isLoading = true
        if let wantId {
            async let likes = try? RexAPI.shared.fetchWantLikeState(wantIds: [wantId])
            async let fetched = try? RexAPI.shared.fetchWantComments(wantId: wantId)
            let (likeState, loadedComments) = await (likes, fetched)
            if let entry = likeState?[wantId] {
                likeCount = entry.count
                likedByMe = entry.likedByMe
            }
            comments = (loadedComments ?? []).filter { !RexAPI.shared.hiddenUsers.contains($0.user_id) }
        } else {
            async let likes = try? RexAPI.shared.fetchLikeState(recommendationIds: [recommendationId])
            async let fetched = try? RexAPI.shared.fetchComments(recommendationId: recommendationId)
            let (likeState, loadedComments) = await (likes, fetched)
            if let entry = likeState?[recommendationId] {
                likeCount = entry.count
                likedByMe = entry.likedByMe
            }
            comments = (loadedComments ?? []).filter { !RexAPI.shared.hiddenUsers.contains($0.user_id) }
        }
        await loadCommentLikes()
        isLoading = false
    }

    /// Dec 17 — the like counts for the comments just loaded. A second
    /// request rather than an embed: the counts live in their own table, and
    /// the comments should appear whether or not this lands.
    private func loadCommentLikes() async {
        guard !comments.isEmpty else { return }
        let likes = (try? await RexAPI.shared.fetchCommentLikes(
            commentIds: comments.map(\.id), isWant: wantId != nil
        )) ?? [:]
        guard !likes.isEmpty else { return }
        for index in comments.indices {
            if let entry = likes[comments[index].id] {
                comments[index].likeCount = entry.count
                comments[index].likedByMe = entry.likedByMe
            }
        }
    }

    /// Optimistic, and rolled back on failure — the same shape as the Rex's
    /// own like button above and the blast version in BlastDetailView.
    private func toggleCommentLike(_ comment: RexComment) async {
        guard let index = comments.firstIndex(where: { $0.id == comment.id }) else { return }
        let next = !comments[index].likedByMe
        comments[index].likedByMe = next
        comments[index].likeCount = max(0, comments[index].likeCount + (next ? 1 : -1))
        do {
            try await RexAPI.shared.setCommentLike(
                commentId: comment.id, isWant: wantId != nil, liked: next
            )
        } catch {
            guard let back = comments.firstIndex(where: { $0.id == comment.id }) else { return }
            comments[back].likedByMe = !next
            comments[back].likeCount = max(0, comments[back].likeCount + (next ? -1 : 1))
        }
    }

    /// Optimistic — the button responds immediately and rolls back on failure.
    private func toggleLike() async {
        let next = !likedByMe
        likedByMe = next
        likeCount = max(0, likeCount + (next ? 1 : -1))
        do {
            if let wantId {
                try await RexAPI.shared.setWantLike(wantId: wantId, liked: next)
            } else {
                try await RexAPI.shared.setLike(recommendationId: recommendationId, liked: next)
            }
        } catch {
            likedByMe = !next
            likeCount = max(0, likeCount + (next ? -1 : 1))
        }
    }

    /// An edit happens in place, where the comment already is, rather than
    /// in a sheet that hides the thread you're correcting yourself in.
    @ViewBuilder
    private func editor(for comment: RexComment) -> some View {
        VStack(alignment: .leading, spacing: RexSpacing.sm) {
            TextField("Comment", text: $editDraft, axis: .vertical)
                .font(RexFont.text(14))
                .focused($editFocused)
                .lineLimit(1...6)
                .padding(.horizontal, RexSpacing.sm)
                .padding(.vertical, 8)
                .background(RexColor.card)
                .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                        .stroke(RexColor.border, lineWidth: 1)
                )
            HStack(spacing: RexSpacing.md) {
                Button("Cancel") { editingId = nil; editDraft = "" }
                    .font(RexFont.text(13))
                    .foregroundStyle(RexColor.mutedForeground)
                Button("Save") { Task { await saveEdit(comment) } }
                    .font(RexFont.text(13, weight: .semibold))
                    .foregroundStyle(RexColor.primary)
                    .disabled(
                        editDraft.trimmingCharacters(in: .whitespaces).isEmpty
                            || editDraft == comment.body
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private func saveEdit(_ comment: RexComment) async {
        let text = editDraft.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        do {
            try await RexAPI.shared.updateComment(id: comment.id, body: text, isWant: wantId != nil)
            editingId = nil
            editDraft = ""
            await reloadComments()
        } catch {
            // Leave the editor open with what they typed still in it.
        }
    }

    private func delete(_ comment: RexComment) async {
        // Gone from the thread straight away; the reload confirms it.
        comments.removeAll { $0.id == comment.id }
        try? await RexAPI.shared.deleteComment(id: comment.id, isWant: wantId != nil)
        await reloadComments()
    }

    private func reloadComments() async {
        if let wantId {
            comments = (try? await RexAPI.shared.fetchWantComments(wantId: wantId)) ?? comments
        } else {
            comments = (try? await RexAPI.shared.fetchComments(recommendationId: recommendationId)) ?? comments
        }
    }


    /// Oct 5 — one comment. Extracted from the body because the thread,
    /// the reply button and the context menu together took the type-checker
    /// past its limit inside the ForEach.
    @ViewBuilder
    private func commentRow(_ comment: RexComment) -> some View {
        let isReply = comment.parent_id != nil
        let name = comment.profiles?.display_name ?? comment.profiles?.username ?? "Someone"
        HStack(alignment: .top, spacing: RexSpacing.sm) {
            UserAvatarView(
                url: comment.profiles?.avatar_url,
                name: name,
                size: isReply ? 22 : 26
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(RexFont.text(13, weight: .semibold))
                    .foregroundStyle(RexColor.foreground)
                if editingId == comment.id {
                    editor(for: comment)
                } else {
                    MentionedText(text: comment.body) { username in
                        Task { await openMention(username) }
                    }
                    // Dec 17 — "would also like to be able to like comments."
                    //
                    // Reply and the edit menu used to be stacked one per
                    // line under the comment, which is why a two-word thread
                    // took four rows. They are one row of actions now, and
                    // the like sits at its head — the same heart, in the same
                    // order, as the Rex's own actions further up the sheet
                    // and a blast suggestion's in BlastDetailView.
                    HStack(spacing: 0) {
                        Button {
                            Task { await toggleCommentLike(comment) }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: comment.likedByMe ? "heart.fill" : "heart")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(comment.likedByMe ? RexColor.destructive : RexColor.mutedForeground)
                                if comment.likeCount > 0 {
                                    Text("\(comment.likeCount)")
                                        .font(RexFont.text(11.5, weight: .semibold))
                                        .foregroundStyle(RexColor.mutedForeground)
                                        .monospacedDigit()
                                }
                            }
                            // The padding is the tap target, on the label
                            // rather than a minHeight on the glyph: a 44pt
                            // frame inside the button is what made the feed
                            // cards too tall, and this row sits in a list of
                            // them.
                            .padding(.vertical, 6)
                            .padding(.trailing, RexSpacing.md)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(comment.likedByMe ? "Unlike this comment" : "Like this comment")

                        // Oct 14 — "can't reply to comments even when clicking
                        // 'reply' button." It was eleven-point text with no
                        // padding and no contentShape: a target about thirty
                        // points by fourteen, sitting inside a row that also
                        // carries a long-press context menu. Most taps landed
                        // on the row. It gets a real target now, and the box it
                        // opens appears with the keyboard, so a tap that does
                        // register is unmistakable.
                        Button {
                            replyingTo = comment
                            openComposer()
                        } label: {
                            Text("Reply")
                                .font(RexFont.text(11.5, weight: .semibold))
                                .foregroundStyle(RexColor.mutedForeground)
                                .padding(.vertical, 6)
                                .padding(.trailing, RexSpacing.md)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        // Dec 5 — "you should be able to edit your comments to go
                        // back and change them" (Phoebe).
                        //
                        // You could. Edit and Delete have been on your own
                        // comments since 17 September — behind a long press, in
                        // the context menu below, which is where the app puts
                        // "things you can do to this" and which nobody has ever
                        // found here. This is the second time the same gap has
                        // been reported as a missing feature: 7 November's "you
                        // also can't delete or edit comments" was the blast
                        // version, and that one really was missing, so wiring the
                        // API looked like the whole answer. It wasn't.
                        //
                        // A control you can see, next to the one visible action
                        // the row already has. The long press stays for anyone
                        // who has learned it.
                        if comment.user_id == RexAPI.shared.currentUserId, editingId == nil {
                            Menu {
                                Button {
                                    editDraft = comment.body
                                    editingId = comment.id
                                    editFocused = true
                                } label: { Label("Edit", systemImage: "pencil") }
                                Button(role: .destructive) {
                                    pendingDelete = comment
                                } label: { Label("Delete", systemImage: "trash") }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(RexColor.mutedForeground)
                                    .padding(.vertical, 6)
                                    .padding(.trailing, RexSpacing.lg)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Edit or delete your comment")
                        }

                        Spacer(minLength: 0)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, isReply ? 26 : 0)
        // Your own comments only. A long press is where the app already puts
        // "things you can do to this" — same as a card in the feed.
        .contextMenu {
            if comment.user_id == RexAPI.shared.currentUserId, editingId == nil {
                Button {
                    editDraft = comment.body
                    editingId = comment.id
                    editFocused = true
                } label: { Label("Edit", systemImage: "pencil") }
                Button(role: .destructive) {
                    pendingDelete = comment
                } label: { Label("Delete", systemImage: "trash") }
            }
        }
    }

    private func post() async {
        let text = draft.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        isPosting = true
        do {
            if let wantId {
                try await RexAPI.shared.addWantComment(wantId: wantId, body: text)
                draft = ""
                comments = (try? await RexAPI.shared.fetchWantComments(wantId: wantId)) ?? comments
                closeComposer()
            } else {
                try await RexAPI.shared.addComment(
                    recommendationId: recommendationId,
                    body: text,
                    // One level: replying to a reply joins its parent's thread
                    // rather than starting a deeper one.
                    parentId: replyingTo?.parent_id ?? replyingTo?.id
                )
                draft = ""
                replyingTo = nil
                comments = (try? await RexAPI.shared.fetchComments(recommendationId: recommendationId)) ?? comments
                closeComposer()
            }
        } catch {
            // Keep the draft so the user doesn't lose what they typed.
        }
        isPosting = false
    }
}


/// Sept 14 — "I pressed the comment icon on the feed and it didn't work".
/// It opened the Rex's page, where the comment box sits at the bottom
/// under every friend's Rex of the same thing — or, for a list or trip
/// before build 38, nowhere at all. Now it opens this: the one Rex, its
/// comments, and the cursor already in the box.
struct CommentsSheet: View {
    let rec: FeedRecommendation
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RexSpacing.md) {
                    HStack(spacing: RexSpacing.sm) {
                        UserAvatarView(
                            url: rec.profiles?.avatar_url,
                            name: rec.profiles?.display_name ?? rec.profiles?.username ?? "?",
                            size: 28
                        )
                        VStack(alignment: .leading, spacing: 1) {
                            Text(rec.items?.title ?? "")
                                .font(RexFont.display(17, weight: .semibold))
                                .foregroundStyle(RexColor.foreground)
                                .lineLimit(2)
                            Text(rec.profiles?.display_name ?? rec.profiles?.username ?? "")
                                .font(RexFont.text(12))
                                .foregroundStyle(RexColor.mutedForeground)
                        }
                    }
                    if let note = rec.note, !note.isEmpty {
                        Text("\u{201C}\(note)\u{201D}")
                            .font(RexFont.text(14))
                            .foregroundStyle(RexColor.foreground.opacity(0.88))
                    }
                    Rectangle().fill(RexColor.divider).frame(height: 1)
                    LikesCommentsView(recommendationId: rec.id, focusOnAppear: true)
                }
                .padding(RexSpacing.page)
            }
            .background(RexColor.background.ignoresSafeArea())
            .navigationTitle("Comments")
            .navigationBarTitleDisplayMode(.inline)
            .rexDismissableKeyboard()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(RexColor.primary)
        .presentationDetents([.medium, .large])
    }
}
