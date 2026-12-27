import Foundation

/// Oct 3 — press coverage under "On Google": one piece per publication, from
/// a hand-kept list of titles worth showing. See RexSearch.articles.
struct RexArticle: Identifiable {
    let publication: String
    let headline: String
    let snippet: String?
    let url: String

    var id: String { url }
}

extension ISO8601DateFormatter {
    /// Postgres hands back timestamps with fractional seconds ("…T09:12:44.
    /// 581293+00:00") and the app writes them without, so a parser fixed to
    /// one shape silently returns nil for the other — which, for a
    /// "have we fetched this already" check, means fetching again every time.
    static let rexFlexible: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func rexDate(from string: String) -> Date? {
        rexFlexible.date(from: string) ?? ISO8601DateFormatter().date(from: string)
    }
}

/// What one Place Details call brings back. Stored on the item afterwards, so
/// the call happens once per place rather than once per view — see
/// 20261003110000_place_details_from_google.sql.
struct RexPlaceDetails {
    let summary: String?
    let openingHours: [String]
    let photoURLs: [String]
    let rating: Double?
    let ratingCount: Int?
    let websiteURL: String?
    /// Oct 12 — whether Google says this place takes reservations. The booking
    /// URL itself sits behind Google's separate Place Actions product, which
    /// this key has no access to, so knowing *that* it books is as far as we
    /// can honestly get — see placeDetails for why guessing the rest is worse.
    var takesBookings: Bool = false
    /// Its Google listing, which is where the Reserve button actually lives.
    var googleMapsURL: String? = nil

    var isEmpty: Bool {
        summary == nil && openingHours.isEmpty && photoURLs.isEmpty
    }

    /// Today's line out of Google's seven, which all read "Monday: 9 am–5 pm".
    /// Google's array starts on Monday; Calendar's weekday is Sunday-first.
    var todayHours: String? {
        guard openingHours.count == 7 else { return nil }
        let weekday = Calendar.current.component(.weekday, from: Date())
        let index = (weekday + 5) % 7
        return openingHours[index]
    }
}

/// `id` is already there, so Identifiable costs nothing and lets an item drive
/// a .sheet(item:) directly — see PlacesWithoutPinView.
struct RexItem: Codable, Identifiable {
    let id: String
    let type: String
    let title: String
    let subtitle: String?
    let image_url: String?
    let genre: String?
    let address: String?
    let google_rating: Double?
    let google_rating_count: Int?
    /// #126 — saved fine on create, just never selected back until now.
    let recipe_text: String?
    /// #45 — same story as recipe_text: createItem writes this fine
    /// (AddRexView's "Link" field), it just was never in this struct at
    /// all, so nothing that read an item back ever saw it.
    let link_url: String?
    /// #158 — same story again: only ever selected via MapPlace before,
    /// which has no notion of stop order. fetchTripStops needs its own
    /// coordinates, in itinerary order, to draw a route.
    let lat: Double?
    let lng: Double?
    /// Sept 29 — where this item came from, so the detail page can link
    /// back to its Google listing. Optional throughout: plenty of items are
    /// typed by hand and have no external source at all.
    let external_id: String?
    let external_source: String?
    /// Oct 3 — Google Place Details, fetched once per place and cached here.
    /// All four are null for anything typed in by hand.
    let summary: String?
    let opening_hours: [String]?
    let google_photo_urls: [String]?
    let details_fetched_at: String?
    /// Oct 5 — the brand domain shared by branches of one chain. Null for
    /// anywhere that isn't part of one.
    let chain_key: String?
    /// Oct 12 — when tickets for an event go on sale. No catalogue publishes
    /// this, so it is null until a person types it, and null is what stops the
    /// app offering a reminder for the school play.
    let tickets_on_sale_at: String?

    init(id: String, type: String, title: String, subtitle: String?, image_url: String?, genre: String?, address: String? = nil, google_rating: Double? = nil, google_rating_count: Int? = nil, recipe_text: String? = nil, link_url: String? = nil, lat: Double? = nil, lng: Double? = nil, external_id: String? = nil, external_source: String? = nil, summary: String? = nil, opening_hours: [String]? = nil, google_photo_urls: [String]? = nil, details_fetched_at: String? = nil, chain_key: String? = nil, tickets_on_sale_at: String? = nil) {
        self.summary = summary
        self.opening_hours = opening_hours
        self.google_photo_urls = google_photo_urls
        self.details_fetched_at = details_fetched_at
        self.chain_key = chain_key
        self.tickets_on_sale_at = tickets_on_sale_at
        self.id = id
        self.type = type
        self.title = title
        self.subtitle = subtitle
        self.image_url = image_url
        self.genre = genre
        self.address = address
        self.google_rating = google_rating
        self.google_rating_count = google_rating_count
        self.recipe_text = recipe_text
        self.link_url = link_url
        self.lat = lat
        self.lng = lng
        self.external_id = external_id
        self.external_source = external_source
    }
}

/// #175 — matches notification_preferences exactly (see the SQL migration),
/// not the web app's PrefRow (which references rec_saved/mention columns
/// that don't actually exist in the table).
struct RexNotificationPreferences: Codable {
    let user_id: String
    var rec_like = true
    var rec_comment = true
    var rec_tagged = true
    var friend_request = true
    var friend_accepted = true
    var friend_new_rec = false
    var blast_new = true
    var blast_comment = true
    var push_enabled = false
}

struct RexProfile: Codable {
    let username: String
    let display_name: String?
    let avatar_url: String?
}

struct RexProfileDetail: Codable, Identifiable {
    let id: String
    let username: String
    let display_name: String?
    let avatar_url: String?
}

/// One person who's Rex'd a given item — "the little rex icon ... should be
/// clickable so you can see a list" (of who). A trimmed-down cousin of
/// FeedRecommendation: just enough to show an avatar, a name (or nothing, if
/// anonymous), and their rating in a simple list.
struct RexerInfo: Codable, Identifiable {
    let id: String
    let user_id: String
    let rating: Double
    let created_at: String
    let is_anonymous: Bool?
    let profiles: RexProfile?
}

/// One row of the recommendation_tags join table, as PostgREST embeds it.
struct RecommendationTagRow: Codable {
    let profiles: RexProfileDetail?
}

/// A friends-of-friends candidate from suggested_friends_for_me, ranked by
/// how many mutual friends you share.
struct SuggestedFriend: Codable, Identifiable {
    let id: String
    let username: String
    let display_name: String?
    let avatar_url: String?
    let mutual_count: Int
    /// Dec 27 — "see who your mutual friends are". Names, not ids: the view
    /// shows them and nothing navigates to one, so resolving profiles a second
    /// time would be a round trip for nothing. Ordered by display name.
    ///
    /// Optional on purpose. Migration 20261227130000 adds it to
    /// suggested_friends_for_me, and a build running before that migration gets
    /// rows without the key — a non-optional would fail to decode the whole
    /// array and take the suggested section down with it.
    var mutual_names: [String]? = nil
}

struct WantRow: Codable, Identifiable {
    let id: String
    let created_at: String
    let item_id: String
    /// Which collection this want sits in, if any — see RexAPI.setWantList.
    var list_id: String?
    let items: RexItem?
}

/// Oct 7 — "have her name at the top! And then maybe the date joined, how
/// many Rexes etc." What profile_basics returns beyond the name: enough about
/// somebody to answer a friend request without accepting one to find out who
/// they are.
struct RexProfileStats: Codable {
    let id: String
    let joined_at: String?
    let rex_count: Int?
    let friend_count: Int?

    var joinedDate: Date? {
        guard let joined_at else { return nil }
        return ISO8601DateFormatter.rexFractional.date(from: joined_at)
            ?? ISO8601DateFormatter().date(from: joined_at)
    }
}

extension ISO8601DateFormatter {
    static let rexFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

/// Oct 7 — a place with no coordinates, for the admin screen that locates or
/// removes them. Carries how much is attached, because deleting one cascades
/// to every Rex and want of it and the screen has to be able to say so before
/// it happens.
struct UnpinnedPlace: Codable, Identifiable {
    let id: String
    let type: String
    let title: String
    let subtitle: String?
    let address: String?
    let image_url: String?
    let rex_count: Int
    let want_count: Int

    var attachedCount: Int { rex_count + want_count }
}

struct Friendship: Codable, Identifiable {
    let id: String
    let requester_id: String
    let addressee_id: String
    let status: String
}

/// Minimal permissive JSON value for the notifications.data JSONB column (shape varies by type).
enum JSONValue: Codable {
    case string(String), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let v = try? container.decode(String.self) { self = .string(v) }
        else if let v = try? container.decode(Double.self) { self = .number(v) }
        else if let v = try? container.decode(Bool.self) { self = .bool(v) }
        else if let v = try? container.decode([String: JSONValue].self) { self = .object(v) }
        else if let v = try? container.decode([JSONValue].self) { self = .array(v) }
        else { self = .null }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let v): try container.encode(v)
        case .number(let v): try container.encode(v)
        case .bool(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        case .array(let v): try container.encode(v)
        case .null: try container.encodeNil()
        }
    }

    var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }
    var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }
    /// Nov 9 — `.number` has been decodable since this type existed and had
    /// no way to read it back out, so every notification carrying a count or
    /// a lead time had to be described without it.
    var numberValue: Double? {
        if case .number(let v) = self { return v }
        return nil
    }
}

struct RexNotification: Codable, Identifiable {
    let id: String
    let actor_id: String?
    let type: String
    let entity_type: String?
    let entity_id: String?
    let data: [String: JSONValue]?
    let read_at: String?
    let created_at: String
    /// Filled in after fetch — there's no FK to embed it via the query.
    var actor: RexProfile?

    var copy: String {
        let who = actor?.display_name ?? actor?.username ?? "Someone"
        // Flattened, because a notification is plain characters: the raw
        // "[words](url)" of a link belongs in the editor, not here.
        let preview = plainLinkText(data?["preview"]?.stringValue ?? "")
        let title = data?["title"]?.stringValue ?? ""
        switch type {
        case "rec_like": return "\(who) liked your Rex"
        case "rec_saved": return "\(who) added your Rex to their collection"
        case "rec_comment": return "\(who) commented: \"\(preview)\""
        case "rec_comment_thread": return "\(who) also commented: \"\(preview)\""
        case "friend_request": return "\(who) sent you a friend request"
        case "friend_accepted": return "\(who) accepted your friend request"
        case "blast_new": return "\(who) put out a blast: \"\(title)\""
        case "blast_comment":
            return data?["has_suggestion"]?.boolValue == true
                ? "\(who) suggested something on your blast \"\(title)\""
                : "\(who) replied to your blast: \"\(preview)\""
        // Oct 14 — "if I reply on a blast, and then someone else replies, I
        // should also get a notification." Same shape as rec_comment_thread:
        // "also", because you are in this one already.
        case "blast_comment_thread":
            return title.isEmpty
                ? "\(who) also replied: \"\(preview)\""
                : "\(who) also replied on \"\(title)\": \"\(preview)\""
        // Oct 15 — rec_tagged has been writing notifications since 22 August
        // and never had a line here, so being tagged on a Rex has always read
        // "New activity". want_tagged is its new twin.
        case "rec_tagged":
            return title.isEmpty
                ? "\(who) tagged you in a Rex"
                : "\(who) tagged you in their Rex of \(title)"
        case "want_tagged":
            return title.isEmpty
                ? "\(who) wants to try something with you"
                : "\(who) wants to try \(title) with you"
        case "mention": return "\(who) tagged you: \"\(preview)\""
        case "friend_new_rec": return "\(who) Rexed \(title.isEmpty ? "something new" : title)"
        // Nov 9 — ticket_reminder has written rows since 12 October with no
        // line here, so the one notification whose whole job is naming a
        // time has been reading "New activity" in the bell.
        case "ticket_reminder":
            let what = title.isEmpty ? "Tickets" : "Tickets for \(title)"
            let lead = Int(data?["lead_minutes"]?.numberValue ?? 0)
            if lead >= 1440 { return "\(what) go on sale tomorrow" }
            if lead >= 60 { return "\(what) go on sale in \(lead / 60) hours" }
            if lead > 0 { return "\(what) go on sale in \(lead) minutes" }
            return "\(what) are on sale now"
        // Nov 9 — the batched nudge. `who` is deliberately unused: the row
        // has no actor, because a pile of requests has no single author.
        case "friend_requests_waiting":
            let n = Int(data?["count"]?.numberValue ?? 0)
            return n == 1
                ? "You have a friend request waiting"
                : "You have \(n) friend requests waiting"
        default: return "New activity"
        }
    }

    /// Recommendation id this notification points at, for non-trip "recommendation"
    /// entity_type notifications (likes, comments, saves, mentions, a friend's new
    /// Rex). This is the *recommendation* id, not the item id — every trigger that
    /// writes entity_type='recommendation' sets entity_id to recommendations.id
    /// (see the notify_rec_like/rec_comment/rec_saved/mention/friend_new_rec
    /// triggers), so passing it straight to ItemDetailView(itemId:) as this used
    /// to do just 404'd. NotificationsView resolves it to the actual item id via
    /// a batched lookup instead, since entity_id is polymorphic and can't be
    /// embedded in the notifications query itself.
    var linkedRecommendationId: String? {
        guard entity_type == "recommendation", let id = entity_id else { return nil }
        guard data?["category"]?.stringValue != "trip" else { return nil }
        return id
    }

    /// Trips are addressed by their recommendation id, so they open the
    /// itinerary rather than a generic item screen.
    var isTrip: Bool {
        entity_type == "recommendation" && data?["category"]?.stringValue == "trip"
    }


    var linkedTitle: String? { data?["title"]?.stringValue }
    /// Oct 5 — "can't click through 'want to try' on the notification
    /// screen." A want's notifications carry entity_type 'want' (the like
    /// trigger added on 3 October, and want comments before it), and the
    /// notification row only knew how to open a 'recommendation' — so they
    /// fell through to the plain, untappable case.
    var linkedWantId: String? {
        guard entity_type == "want", let id = entity_id else { return nil }
        return id
    }

    /// Oct 11 — "can't click on any of the replies."
    ///
    /// A reply to your blast carries entity_type 'request' and the blast's own
    /// id. The notifications screen knew how to open a recommendation, a want,
    /// a trip and a person, and had no branch for this — so the one kind of
    /// notification that is literally somebody answering you was the one you
    /// couldn't follow. Push has routed it correctly since 5 October; only the
    /// list hadn't caught up.
    var linkedBlastId: String? {
        guard entity_type == "request", let id = entity_id else { return nil }
        return id
    }

    var linksToFriends: Bool {
        entity_type == "friendship" || type == "friend_request" || type == "friend_accepted"
    }
}

struct MapRecStub: Codable {
    let id: String
    let rating: Double
    let user_id: String
    /// The trip this stop belongs to, if any — points at the trip's own
    /// recommendation id, not an item id.
    let trip_id: String?
    let profiles: RexProfile?
}

/// One pin per place — matches the decided map behavior (consolidated, not per-person).
/// `recommendations` is only ever non-empty (PostgREST's `!inner` join guarantees that),
/// so a place whose only Rex got deleted never lingers as an orphan pin.
/// Dec 27 - a place Rex'd by a friend of a friend, with nobody attached.
///
/// A separate type from MapPlace rather than MapPlace with an empty
/// `recommendations` array, and deliberately: MapPlace carries the people
/// who have been, and the whole point here is that there is nobody to
/// carry. A type with no field for a name cannot grow a leak later.
struct AnonymousMapPlace: Codable, Identifiable {
    let item_id: String
    let title: String
    let subtitle: String?
    let type: String
    let genre: String?
    let address: String?
    let lat: Double?
    let lng: Double?
    let image_url: String?
    let chain_key: String?
    let avg_rating: Double?
    let rexer_count: Int

    var id: String { item_id }

    /// What the pin says instead of a name. A count, never a who - and
    /// phrased so one person does not become "1 person", which reads like
    /// a redaction and invites guessing who.
    var rexerCountSummary: String {
        rexer_count <= 1
            ? "Rex'd by a friend of a friend"
            : "Rex'd by \(rexer_count) friends of friends"
    }

    /// The averaged rating, to one place, or nil where there is none.
    var ratingText: String? {
        guard let avg_rating else { return nil }
        return String(format: "%.1f", avg_rating)
    }
}

struct MapPlace: Codable, Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let type: String
    let genre: String?
    let address: String?
    let lat: Double?
    let lng: Double?
    let image_url: String?
    /// Oct 5 — which chain this belongs to, so the map can find the branches
    /// of it that nobody has been to.
    var chain_key: String? = nil
    let recommendations: [MapRecStub]

    /// Trips this place is a stop on.
    var tripIds: [String] {
        Array(Set(recommendations.compactMap { $0.trip_id }))
    }

    /// One row per person who has been.
    ///
    /// Oct 15 — the pin sheet read "Rex'd by phoebebragg and phoebebragg",
    /// which is what put this here. Adding a place you had already Rex'd to a
    /// trip writes a second recommendation row for it — trip_id set, rating 0,
    /// no note — and the map's query has no trip_id filter, so the same person
    /// arrives twice: once for what they said, once for the stop.
    ///
    /// The real one wins, which is also why this is sorted by rating: a stop
    /// row carries no rating at all, so it loses to anything its author
    /// actually said about the place.
    var rexers: [MapRecStub] {
        var best: [String: MapRecStub] = [:]
        for stub in recommendations {
            if let existing = best[stub.user_id], existing.rating >= stub.rating { continue }
            best[stub.user_id] = stub
        }
        // Stable order: the people the query returned first, deduplicated.
        var seen = Set<String>()
        return recommendations.compactMap { stub in
            guard seen.insert(stub.user_id).inserted else { return nil }
            return best[stub.user_id]
        }
    }

    /// What people actually rated it. A trip-stop row has a rating of zero
    /// because nobody gave it one, and averaging that in drags the number
    /// down with a score nobody said.
    var realRatings: [Double] {
        rexers.map(\.rating).filter { $0 > 0 }
    }

    /// "Ava" if one recommender, "Rex'd by several friends" if more than one.
    var recommenderSummary: String {
        let names = rexers.compactMap { $0.profiles?.display_name ?? $0.profiles?.username }
        if names.count == 1 { return names[0] }
        if names.isEmpty { return "A friend" }
        return "Rex'd by several friends"
    }
}

struct RexCreator: Codable {
    let slug: String
    let name: String
    let color: String
    let emoji: String?
}

struct FeedRecommendation: Codable, Identifiable {
    let id: String
    /// Oct 18 — when a queued Rex post is meant to go out, so the admin
    /// screen can say. Null on every ordinary row and absent from most
    /// selects, hence the default.
    var scheduled_at: String? = nil
    let rating: Double
    let note: String?
    let created_at: String
    let photo_url: String?
    let photo_urls: [String]?
    let tags: [String]?
    let user_id: String
    let item_id: String
    let items: RexItem?
    let profiles: RexProfile?
    let creators: RexCreator?
    /// Optional heading a trip stop sits under (e.g. "Brunch"). Only present on
    /// trip-stop queries, hence optional everywhere else.
    let trip_section: String?
    /// Posted without a name on it. Optional so the app keeps working against a
    /// database where the migration hasn't been run.
    let is_anonymous: Bool?
    /// Optional heading a list item sits under — list_id/list_section mirror
    /// trip_id/trip_section exactly, just for the "List" category.
    let list_section: String?
    /// Whether a list item shows on the main feed on its own, independent of
    /// the list itself showing there. Optional/defaulted true client-side so
    /// this keeps working against a database where the migration hasn't run
    /// yet, and for every query that doesn't select it at all.
    let show_in_feed: Bool?
    /// #162 — friends tagged on this Rex ("went here with Phoebe"). Optional
    /// so this keeps working against a database where the migration hasn't
    /// run yet, and for every query that doesn't select it at all.
    let recommendation_tags: [RecommendationTagRow]?
    var taggedFriends: [RexProfileDetail] { (recommendation_tags ?? []).compactMap { $0.profiles } }

    /// A want rather than a Rex — someone saying they'd like to try this. The
    /// feed carries both, and an unrated row is what marks the difference.
    var isWant: Bool { id.hasPrefix("want-") }

    /// A blast — someone asking for recommendations rather than giving one.
    var isBlast: Bool { id.hasPrefix("blast-") }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    var createdDate: Date? {
        FeedRecommendation.isoFormatter.date(from: created_at)
            ?? ISO8601DateFormatter().date(from: created_at)
    }

    /// Oct 14 — "you should also have a search bar on your profile / friends
    /// profiles."
    ///
    /// Matches on more than the title because a profile is how people find a
    /// thing they half-remember: the note they wrote, the tags, the street,
    /// the section of the list it sits under. "That tapas place in Lisbon"
    /// should find it from either word.
    func matches(query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if needle.isEmpty { return true }
        // Every word has to land somewhere, not necessarily the same somewhere
        // — "lisbon tapas" matches a title and an address between them.
        let haystack: [String] = [
            items?.title, items?.subtitle, items?.address, items?.genre,
            note, trip_section, list_section, profiles?.display_name,
        ].compactMap { $0?.lowercased() } + (tags ?? []).map { $0.lowercased() }
        return needle.split(separator: " ").allSatisfy { word in
            haystack.contains { $0.contains(word) }
        }
    }
}

/// #132 — a reply to a blast (public.request_comments). suggested_item_id is
/// "reply with an actual place/book/etc", which the compose UI has sent since
/// 3 October; fetchRequestComments decodes it and the embedded item since
/// 9 November, having asked the server for both in between without ever
/// reading them.
struct RequestComment: Codable, Identifiable {
    let id: String
    let request_id: String
    let user_id: String
    let body: String
    let created_at: String
    let profiles: RexProfile?
    /// Sept 7 — set when this is a reply to another suggestion rather than
    /// a suggestion of its own. One level only; see the migration.
    var parent_id: String?
    /// Oct 3 — "when you reply to a blast, you should be able to tag Rex to
    /// the response." A reply that names somewhere is useful; a reply that
    /// attaches the actual Rex is the thing the blast was asking for.
    var suggested_item_id: String?
    var items: RexItem?
    /// Dec 27 — "please enable adding collections as a response to a blast".
    /// The sibling of suggested_item_id: a reply can answer with a whole
    /// collection instead of a single Rex, which is the right shape of answer
    /// to "where should we eat in Lisbon?". Nil on every reply until migration
    /// 20261227100000 has been run.
    var suggested_list_id: String?
    var collection: RexList?
    /// Filled in after fetch, the same way notifications fill in their actor.
    var likeCount: Int = 0
    var likedByMe: Bool = false
}

/// One of the user's own curated lists (hitlist_lists) — e.g. "Baby Recs".
struct RexList: Codable, Identifiable {
    let id: String
    let name: String
    let emoji: String?
    let item_type: String?
    let visibility: String?
    let created_at: String?
    /// Owner — used to credit followed and shared collections.
    let user_id: String?
    /// Oct 12 — the heading this sits under on the Collections tab, in the
    /// owner's own words. Null means ungrouped.
    var topic: String? = nil
    /// Where it sits among its siblings. Null sorts last — see the migration.
    var sort_order: Int? = nil
}

/// A recommendation the user saved from someone else's post.
struct SavedPost: Codable, Identifiable {
    let id: String
    let created_at: String?
    let list_id: String?
    let recommendation_id: String
    let recommendations: FeedRecommendation?
    /// Sept 8 — a collection can group under headings and hold a
    /// deliberate order, the same way a trip and a list already could.
    /// Both null for anything saved before that, and for anything saved
    /// from the feed's own bookmark button, which has no heading in mind.
    var section: String? = nil
    var sort_order: Int? = nil
    /// Oct 14 — "I would also like to be able to add a short note alongside
    /// each item on a list." What to do about the thing, as opposed to the
    /// Rex's own note, which is what somebody thought of it.
    var note: String? = nil
}

struct RexComment: Codable, Identifiable {
    let id: String
    let body: String
    let created_at: String
    let user_id: String
    let profiles: RexProfile?
    /// Oct 5 — "enable replies to comments (like in Instagram)." One level
    /// only, same as blast replies: a reply to a reply hangs off the same
    /// parent, because a thread that nests forever is unreadable on a phone
    /// and the conversation is the same one either way.
    var parent_id: String?
    /// Dec 17 — "would also like to be able to like comments." Filled in
    /// after the fetch, exactly as RequestComment's pair are: the rows come
    /// back from their own table and are merged in by id, so neither of
    /// these is ever decoded (fetchComments decodes a private Row struct,
    /// and a synthesised Codable init would throw on the missing keys).
    var likeCount: Int = 0
    var likedByMe: Bool = false
}

/// A weekly leaderboard entry from the top_rexxers_weekly RPC.
struct TopRexxer: Codable, Identifiable {
    let user_id: String
    let username: String
    let display_name: String?
    let avatar_url: String?
    let rex_count: Int

    var id: String { user_id }
}

/// Explore tab. Most-Rex'd items this week, from trending_items_weekly.
struct TrendingItem: Codable, Identifiable {
    let item_id: String
    let title: String
    let subtitle: String?
    let image_url: String?
    let type: String
    let rex_count: Int
    /// Nov 22 — where the item came from, so the shelf can tell catalogue art
    /// from somebody's camera roll. The image URL cannot: a Google Place
    /// photo is copied into our own bucket, to the same path a personal photo
    /// is uploaded to. See ShelfArt.trusted and the migration that added it.
    /// Optional so an app build older than that migration still decodes.
    let external_source: String?
    /// Option D — up to four photographs of this thing, newest first. The
    /// shelf is called "most Rex'd", and one person's picture undersells
    /// that. Null to a signed-out caller: a count is not personal, somebody's
    /// photograph is.
    let rex_photos: [String]?
    /// Option A — a trip has no catalogue picture of its own, so its cover
    /// comes from its stops: their photographs first, and a map of their
    /// coordinates when there are none. Both null unless signed in.
    let trip_photos: [String]?
    let trip_lats: [Double]?
    let trip_lngs: [Double]?

    var id: String { item_id }
}

/// Explore tab. A shelf curated by the named Rex team members — either
/// their own pick or something credited elsewhere via source_label.
struct EditorialCollection: Codable, Identifiable {
    let id: String
    let title: String
    let source_label: String
    let category: String?
    let editorial_collection_items: [EditorialCollectionItem]?

    var items: [EditorialCollectionItem] { editorial_collection_items ?? [] }
}

struct EditorialCollectionItem: Codable, Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let image_url: String?
    let item_id: String?
    let link_url: String?
    /// Oct 3 — "If you add a trip to the Rexpert shelves, the card shows just
    /// the overview not the stops. Should take you to the trip summary page."
    /// A shelf item only knew its item id, and an item id opens the item page;
    /// a trip's stops live on its *recommendation*, which is what
    /// TripDetailView needs. Knowing the type is what lets the tap branch.
    let items: ItemType?

    struct ItemType: Codable {
        let type: String
    }

    var isTrip: Bool { items?.type == "trip" }
    /// Oct 14 — "when I click on a list it should take me to the list with the
    /// component Rexes." Same fault the trip above had on 3 October, and only
    /// the trip was fixed: a list is also a page whose point is what is inside
    /// it, and its contents hang off its recommendation rather than its item.
    var isList: Bool { items?.type == "list" }
}

// MARK: - Import (#109 "Lists" category, #15/#38 native trip import)

/// One recommendation as the extraction edge function returned it, before
/// it's ever touched the database. Mirrors the web importer's ExtractedRec
/// (src/lib/import.functions.ts) and the edge function's EXTRACTION_TOOL
/// schema exactly — same shape either client asked for it.
/// Oct 12 — "have a card on the feed that has a special button — 'Gemma has
/// set a reminder for tickets'."
///
/// A friend waiting on a ticket release. It is not a Rex and deliberately
/// isn't modelled as one: nobody is recommending anything, they are telling you
/// a date is coming, and the useful thing to do about it is set your own alarm
/// rather than read their opinion.
struct TicketReminderRow: Codable, Identifiable {
    let id: String
    let remind_at: String
    let items: RexItem?
    let profiles: RexProfileDetail?
}

/// Oct 13 — one thing in somebody's ordered library.
///
/// `position` is a place in a list, not a score. It is a float so inserting
/// between two neighbours touches one row rather than renumbering everything
/// below it; the app never shows it, only the order it produces.
struct RankedItem: Codable, Identifiable {
    let id: String
    let item_id: String
    let category: String
    let position: Double
    let items: RexItem?
}

/// What a pasted Instagram or TikTok link turned out to be.
///
/// `truncated` is Instagram's doing: it publishes a caption's first 400
/// characters to anything reading the page's metadata, so a long method stops
/// mid-sentence. Saying so is the honest option — the alternative is three
/// quarters of a recipe that looks complete.
struct ExtractedLink: Codable {
    let category: String
    let title: String
    let recipeText: String?
    let note: String?
    /// For a place: the name plus its city, ready to search for the real venue
    /// rather than creating a nameless item from a caption.
    let searchHint: String?
    let thumbnail: String?
    let author: String?
    let sourceUrl: String
    let truncated: Bool
}

struct ExtractedRec: Codable {
    let title: String
    let creator: String?
    let note: String?
    let rating: Double?
    let type: String?
    let section: String?
    /// Oct 4 — "if you have an itinerary for golf and travel then hotel and
    /// food options in the appendix, it does not extract correctly."
    ///
    /// A trip plan usually isn't one list: an itinerary by day, then a
    /// reference section at the back grouped by category. Those are two
    /// different kinds of grouping, and with only one `section` field the
    /// second one was flattened into the days. This carries the level above,
    /// so "Hotels" in an appendix stays distinguishable from a day.
    let parent_section: String?
    let url: String?

    /// What the rest of the app files this item under. A heading inside a
    /// named part of the document keeps both, because "Hotels" on its own
    /// reads like a day of the trip once it's in an itinerary.
    var resolvedSection: String? {
        let section = self.section?.trimmingCharacters(in: .whitespaces)
        let parent = parent_section?.trimmingCharacters(in: .whitespaces)
        switch (section?.isEmpty == false ? section : nil, parent?.isEmpty == false ? parent : nil) {
        case let (section?, parent?):
            // Not when the model has repeated itself, which it sometimes does
            // on a document with one level.
            return section.caseInsensitiveCompare(parent) == .orderedSame
                ? section
                : "\(parent) \u{00B7} \(section)"
        case let (section?, nil): return section
        case let (nil, parent?): return parent
        case (nil, nil): return nil
        }
    }
}

/// A row in import_staging — an extracted recommendation waiting to be
/// reviewed and turned into a real item + recommendation. Field names match
/// the table columns directly since this is decoded straight from PostgREST.
struct ImportStagingRow: Codable, Identifiable, Hashable {
    let id: String
    let source: String
    let raw_title: String
    let raw_creator: String?
    let raw_note: String?
    let raw_rating: Double?
    let suggested_type: String?
    let raw_section: String?
    let raw_url: String?
    let resolved_item_id: String?
    let resolved_external_id: String?
    let resolved_external_source: String?
    let resolved_image_url: String?
    let resolved_subtitle: String?
    let resolved_genre: String?
    let status: String
}

/// Sept 7 — one of your own existing Rex, offered when naming a trip stop or
/// a list item. Wraps the catalogue hit with what *you* said about it, so
/// picking it brings your rating and note across rather than just the name.
struct MyRexHit: Identifiable {
    let hit: RexSearchHit
    let rating: Double
    let note: String?
    /// Oct 3 — the catalogue row behind it. RexSearchHit keys itself by
    /// external id where there is one, so it can't be used as an item id, and
    /// attaching a Rex to a blast reply needs the real one.
    var itemId: String = ""
    var type: String = "place"

    var id: String { hit.id }
}


/// Sept 14 — someone you might add, from a friend's friend list or your
/// contacts. `connection` is your own relationship to them, worked out by
/// the database in the same query: "none", "requested" (you asked them),
/// "requested_you" (they asked you), "friend", or "you".
/// Dec 27 - a collection somebody sent you, with who sent it and anything
/// they said. The list itself is a pointer to theirs, so it changes under
/// you as they edit it; this wrapper is only the delivery.
struct RexSentList: Identifiable {
    let id: String
    let list: RexList
    let note: String?
    let createdAt: String?
    let seenAt: String?
    let senderId: String
    let senderName: String
    let senderAvatarURL: String?

    var isUnseen: Bool { seenAt == nil }
}

struct FoundPerson: Codable, Identifiable, Hashable {
    let id: String
    let username: String
    let display_name: String?
    let avatar_url: String?
    var connection: String

    var name: String { display_name?.isEmpty == false ? display_name! : username }
}

/// Dec 7 — an event's identity.
///
/// "I have previously put in a play (Eurotrash) at the young vic and then
/// inputted another play at the young vic and it's overridden my previous
/// input but kept the Eurotrash in the title." (Phoebe, 2 December)
///
/// Every event in Rex arrives through Google Places, because that is the only
/// catalogue the app searches for one — there is no Ticketmaster, whatever
/// the note in createItem has been promising since July. Google Places knows
/// venues. So an event was being filed under the VENUE's place id, which
/// means every play at the Young Vic is the same row: createItem looked up
/// the external id, found Eurotrash, returned it, and the second play became
/// a second Rex on the first play. Her input was not saved anywhere. It was
/// pointed at something else.
///
/// It is also why "events like theatre shows and plays are not coming up when
/// searched", the same afternoon. Searching an event searches Places, Places
/// answers with the theatre, and the production was never a thing the app
/// could find because it was never a thing the app stored.
///
/// So an event is the production AND the venue, and its external id says so:
/// "<venue place id>#<the title, flattened>". The dedupe that matters still
/// works — two people adding the same play at the same theatre land on one
/// row — and the one that was destroying work does not.
///
/// The venue id stays recoverable because it is genuinely useful: the Young
/// Vic's opening hours, photos and Google listing all belong on a page about
/// a play there. Everything before the "#" is the venue; see `venuePlaceId`.
enum RexEventIdentity {
    /// Google place ids are base64-ish and never contain "#", so it is safe
    /// as a separator and safe to split on.
    static let separator: Character = "#"

    static func compose(venuePlaceId: String, title: String) -> String {
        let flattened = title.lowercased()
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .reduce(into: "") { $0.unicodeScalars.append($1) }
        guard !flattened.isEmpty else { return venuePlaceId }
        return "\(venuePlaceId)\(separator)\(flattened)"
    }

    /// The venue out of an event's composed id, or the id unchanged for
    /// everything that was never composed — which is every place, and every
    /// event stored before today.
    static func venuePlaceId(from externalId: String?) -> String? {
        guard let externalId, !externalId.isEmpty else { return nil }
        let venue = externalId.split(separator: separator, maxSplits: 1).first.map(String.init)
        return (venue?.isEmpty == false) ? venue : nil
    }
}

extension RexItem {
    /// The Google place this item sits at, for the calls that genuinely want
    /// a venue: place details, and the "See on Google Maps" link. An event
    /// carries its venue behind its own identity — see RexEventIdentity.
    var googleVenuePlaceId: String? {
        guard external_source == "google_places" else { return nil }
        return RexEventIdentity.venuePlaceId(from: external_id)
    }
}
