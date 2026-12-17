import UIKit
import SwiftUI
import Capacitor
import GoogleMaps

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        window = UIWindow(windowScene: windowScene)
        // Native SwiftUI rewrite in progress — screens not yet ported still live only
        // in the Capacitor/WebView build. See CAPBridgeViewController() for that path.
        #if DEBUG
        // -RexCardHarness 1 renders a feed card against a mock, so card
        // layout can be looked at without a session. See CardLayoutHarness.
        if UserDefaults.standard.bool(forKey: "RexCardHarness") {
            window?.rootViewController = UIHostingController(rootView: CardLayoutHarness())
            window?.overrideUserInterfaceStyle = .light
            window?.makeKeyAndVisible()
            return
        }
        if UserDefaults.standard.bool(forKey: "RexHeaderHarness")
            || UserDefaults.standard.bool(forKey: "RexPlaceHarness") {
            window?.rootViewController = UIHostingController(rootView: HeaderHarness())
            window?.overrideUserInterfaceStyle = .light
            window?.makeKeyAndVisible()
            return
        }
        if UserDefaults.standard.bool(forKey: "RexMapHarness") {
            window?.rootViewController = UIHostingController(rootView: MapLayoutHarness())
            window?.overrideUserInterfaceStyle = .light
            window?.makeKeyAndVisible()
            return
        }
        if UserDefaults.standard.bool(forKey: "RexCommentHarness") {
            window?.rootViewController = UIHostingController(rootView: CommentRowHarness())
            window?.overrideUserInterfaceStyle = .light
            window?.makeKeyAndVisible()
            return
        }
        if UserDefaults.standard.bool(forKey: "RexShelfHarness") {
            window?.rootViewController = UIHostingController(rootView: ShelfTileHarness())
            window?.overrideUserInterfaceStyle = .light
            window?.makeKeyAndVisible()
            return
        }
        #endif
        window?.rootViewController = UIHostingController(rootView: RootView())
        // Belt and braces alongside RootView's .preferredColorScheme — this
        // catches anything hosted directly off the window rather than through
        // that SwiftUI tree (a UIKit-presented sheet, for instance).
        window?.overrideUserInterfaceStyle = .light
        window?.makeKeyAndVisible()

        SceneDelegateProxy.shared.scene(scene, willConnectTo: session, options: connectionOptions)
        handleLaunchActivity(connectionOptions)
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        SceneDelegateProxy.shared.scene(scene, openURLContexts: URLContexts)
    }

    /// Oct 5 — "if you have the app already on your phone, it should take you
    /// to the app, not the webpage."
    ///
    /// A find-rex.com link tapped in WhatsApp arrives here as a browsing
    /// activity, because App.entitlements claims the domain and Apple has
    /// fetched /.well-known/apple-app-site-association from it. Unclaimed
    /// paths fall through to the Capacitor proxy and then to Safari, so a
    /// link we don't have a screen for still opens rather than dying here.
    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        if userActivity.activityType == NSUserActivityTypeBrowsingWeb,
           let url = userActivity.webpageURL,
           RexPushRouter.shared.route(from: url) {
            return
        }
        SceneDelegateProxy.shared.scene(scene, continue: userActivity)
    }

    /// The same, for a link that opens the app from cold: iOS hands the
    /// launching activity to the connection options rather than calling the
    /// method above.
    private func handleLaunchActivity(_ options: UIScene.ConnectionOptions) {
        guard let activity = options.userActivities.first(where: {
            $0.activityType == NSUserActivityTypeBrowsingWeb
        }), let url = activity.webpageURL else { return }
        RexPushRouter.shared.route(from: url)
    }
}

#if DEBUG
import SwiftUI

/// TEMPORARY — a way to look at a feed card without a session.
///
/// Nov 22. Build 107 shipped a feed with no margins: "there is no margin at
/// the side of the screen any more. Or buffer between items." The cause was
/// an action row whose minimum width exceeded the card's, which forced the
/// card wider than the screen; a vertical ScrollView centres oversized
/// content, so both margins went off the edges at once.
///
/// That was shipped unseen, because the simulator has no session and the feed
/// is behind sign-in. This renders a real RecommendationCardView, in the
/// feed's own container geometry, against decoded JSON — so the fix can be
/// looked at rather than reasoned about.
///
/// Reached only with `-RexCardHarness 1` on the launch arguments, and only in
/// a DEBUG build. Delete once the card layout has a settled home.
struct CardLayoutHarness: View {

    private static let json = """
    {
      "id": "harness-1",
      "rating": 8,
      "note": "Delicious spot for a galette lunch. Le Chevre every day. Wash it down with a cup of cidre.",
      "created_at": "2026-11-22T08:00:00Z",
      "photo_url": null,
      "photo_urls": ["https://image.tmdb.org/t/p/w500/20i4nShZZg1g1VFHSB8xpaYM4r7.jpg","https://image.tmdb.org/t/p/w500/20i4nShZZg1g1VFHSB8xpaYM4r7.jpg"],
      "tags": ["galettes", "cidre"],
      "user_id": "harness-user",
      "item_id": "harness-item",
      "trip_section": null,
      "is_anonymous": false,
      "list_section": null,
      "show_in_feed": true,
      "recommendation_tags": null,
      "items": {
        "id": "harness-item",
        "type": "place",
        "title": "TYCOZ - CRÊPERIE & OYSTER BAR",
        "subtitle": "2021 · Crêperie",
        "image_url": null,
        "genre": "Crêperie",
        "address": "Paris",
        "lat": 51.5136,
        "lng": -0.1365
      },
      "profiles": {
        "username": "phoebe",
        "display_name": "Phoebe",
        "avatar_url": null
      },
      "creators": null
    }
    """


    private static let bookJson = """
    {
      "id": "harness-2",
      "rating": 9,
      "note": "Furiously funny and then, without warning, very sad. I read it in two sittings and immediately made Gemma buy it.",
      "created_at": "2026-11-21T19:00:00Z",
      "photo_url": null,
      "photo_urls": null,
      "tags": null,
      "user_id": "harness-user",
      "item_id": "harness-book",
      "trip_section": null,
      "is_anonymous": false,
      "list_section": null,
      "show_in_feed": true,
      "recommendation_tags": null,
      "items": {
        "id": "harness-book",
        "type": "book",
        "title": "Fundamentally",
        "subtitle": "Nussaibah Younis · 2025",
        "image_url": "https://covers.openlibrary.org/b/id/15195855-M.jpg",
        "genre": "Fiction",
        "address": null
      },
      "profiles": {
        "username": "katy_finnis",
        "display_name": "Kathryn",
        "avatar_url": null
      },
      "creators": null
    }
    """

    /// Nov 28 — a want, so the strip's right-hand end reads "Wants to try"
    /// rather than the poster's heart, and a screen category, so the year
    /// comes back out of the subtitle onto its own line. The "want-" prefix
    /// is what FeedRecommendation.isWant actually looks at.
    private static let tvJson = """
    {
      "id": "want-harness-3",
      "rating": 0,
      "note": "New season coming soon!! Love this series.",
      "created_at": "2026-11-25T09:00:00Z",
      "photo_url": null,
      "photo_urls": null,
      "tags": null,
      "user_id": "harness-user",
      "item_id": "harness-tv",
      "trip_section": null,
      "is_anonymous": false,
      "list_section": null,
      "show_in_feed": true,
      "recommendation_tags": null,
      "items": {
        "id": "harness-tv",
        "type": "tv",
        "title": "Unforgotten",
        "subtitle": "2015 · Crime drama",
        "image_url": null,
        "genre": "Crime drama",
        "address": null,
        "lat": null,
        "lng": null
      },
      "profiles": {
        "username": "lizzieeverard",
        "display_name": "lizzieeverard",
        "avatar_url": null
      },
      "creators": null
    }
    """

    /// Nov 29 — the two cards whose subject is other cards. Both were shipped
    /// in build 115 having never been watched render: the harness had no trip
    /// and no list, and the simulator has no session to fetch either with.
    /// Preset children are what let them be looked at here.
    private static let tripJson = """
    {
      "id": "harness-trip",
      "rating": 9,
      "note": "Four days of eating. The 11th is where everything good is — we barely left it after the first morning.",
      "created_at": "2026-11-24T10:00:00Z",
      "photo_url": null,
      "photo_urls": null,
      "tags": null,
      "user_id": "harness-user",
      "item_id": "harness-trip-item",
      "trip_section": null,
      "is_anonymous": false,
      "list_section": null,
      "show_in_feed": true,
      "recommendation_tags": null,
      "items": {
        "id": "harness-trip-item",
        "type": "trip",
        "title": "Paris pour le weekend",
        "subtitle": null,
        "image_url": null,
        "genre": null,
        "address": null,
        "lat": null,
        "lng": null
      },
      "profiles": {
        "username": "phoebe",
        "display_name": "Phoebe",
        "avatar_url": null
      },
      "creators": null
    }
    """

    private static let listJson = """
    {
      "id": "harness-list",
      "rating": 0,
      "note": "Every pub in London worth crossing town for. Kept adding to it all year.",
      "created_at": "2026-11-20T18:00:00Z",
      "photo_url": null,
      "photo_urls": null,
      "tags": null,
      "user_id": "harness-user",
      "item_id": "harness-list-item",
      "trip_section": null,
      "is_anonymous": false,
      "list_section": null,
      "show_in_feed": true,
      "recommendation_tags": null,
      "items": {
        "id": "harness-list-item",
        "type": "list",
        "title": "Pubs worth the journey",
        "subtitle": null,
        "image_url": null,
        "genre": null,
        "address": null,
        "lat": null,
        "lng": null
      },
      "profiles": {
        "username": "katy_finnis",
        "display_name": "Kathryn",
        "avatar_url": null
      },
      "creators": null
    }
    """

    /// One stop or list item. The deliberate `nil` image on one of them is
    /// the case the strip has to survive: a place somebody added by hand with
    /// no photograph, which falls to the category's mascot.
    /// Nov 29 — "blasts should be their own colour", and "I want to see how
    /// many responses have been submitted on a blast". The "blast-" prefix is
    /// what FeedRecommendation.isBlast actually looks at, the same way
    /// "want-" works on the TV mock above.
    private static let blastJson = """
    {
      "id": "blast-harness-4",
      "rating": 0,
      "note": "Anywhere good for a long lunch in Venice? Somewhere we can sit outside and stay for three hours.",
      "created_at": "2026-11-29T09:00:00Z",
      "photo_url": null,
      "photo_urls": null,
      "tags": null,
      "user_id": "harness-user",
      "item_id": "harness-blast-item",
      "trip_section": null,
      "is_anonymous": false,
      "list_section": null,
      "show_in_feed": true,
      "recommendation_tags": null,
      "items": {
        "id": "harness-blast-item",
        "type": "place",
        "title": "Any Venice restaurant or bar Rex?",
        "subtitle": null,
        "image_url": null,
        "genre": null,
        "address": null,
        "lat": null,
        "lng": null
      },
      "profiles": {
        "username": "katy_finnis",
        "display_name": "Kathryn",
        "avatar_url": null
      },
      "creators": null
    }
    """

    private var blast: FeedRecommendation? {
        try? JSONDecoder().decode(FeedRecommendation.self, from: Data(Self.blastJson.utf8))
    }

    private static func childJson(id: String, title: String, type: String,
                                  image: String?) -> String {
        let imageField = image.map { "\"\($0)\"" } ?? "null"
        return """
        {
          "id": "\(id)",
          "rating": 8,
          "note": null,
          "created_at": "2026-11-24T10:00:00Z",
          "photo_url": null,
          "photo_urls": null,
          "tags": null,
          "user_id": "harness-user",
          "item_id": "\(id)-item",
          "trip_section": null,
          "is_anonymous": false,
          "list_section": null,
          "show_in_feed": false,
          "recommendation_tags": null,
          "items": {
            "id": "\(id)-item",
            "type": "\(type)",
            "title": "\(title)",
            "subtitle": null,
            "image_url": \(imageField),
            "genre": null,
            "address": null,
            "lat": null,
            "lng": null
          },
          "profiles": {
            "username": "phoebe",
            "display_name": "Phoebe",
            "avatar_url": null
          },
          "creators": null
        }
        """
    }

    private static func children(
        _ rows: [(prefix: String, title: String, type: String, image: String?)]
    ) -> [FeedRecommendation] {
        rows.enumerated().compactMap { index, row in
            let json = childJson(id: "\(row.prefix)-\(index)", title: row.title,
                                 type: row.type, image: row.image)
            return try? JSONDecoder().decode(FeedRecommendation.self,
                                             from: Data(json.utf8))
        }
    }

    /// Five stops: a long name that has to truncate, a short one, and one
    /// with no picture at all.
    private var tripStops: [FeedRecommendation] {
        Self.children([
            ("stop", "Le Chateaubriand", "place", "https://image.tmdb.org/t/p/w500/20i4nShZZg1g1VFHSB8xpaYM4r7.jpg"),
            ("stop", "Clamato", "place", "https://covers.openlibrary.org/b/id/15195855-M.jpg"),
            ("stop", "Septime La Cave et le Bar à Vin", "place", nil),
            ("stop", "Du Pain et des Idées", "place", "https://image.tmdb.org/t/p/w500/20i4nShZZg1g1VFHSB8xpaYM4r7.jpg"),
            ("stop", "Chez Alain Miam Miam", "place", "https://covers.openlibrary.org/b/id/15195855-M.jpg"),
        ])
    }

    /// Seven, so the count line says seven and the arrow has something to
    /// point at.
    private var listItems: [FeedRecommendation] {
        Self.children([
            ("item", "The Marksman", "place", "https://image.tmdb.org/t/p/w500/20i4nShZZg1g1VFHSB8xpaYM4r7.jpg"),
            ("item", "The Pelton Arms", "place", nil),
            ("item", "The Royal Oak, Borough", "place", "https://covers.openlibrary.org/b/id/15195855-M.jpg"),
            ("item", "The Harp", "place", "https://image.tmdb.org/t/p/w500/20i4nShZZg1g1VFHSB8xpaYM4r7.jpg"),
            ("item", "The Cow", "place", "https://covers.openlibrary.org/b/id/15195855-M.jpg"),
            ("item", "The Pineapple", "place", nil),
            ("item", "The Anchor & Hope", "place", "https://image.tmdb.org/t/p/w500/20i4nShZZg1g1VFHSB8xpaYM4r7.jpg"),
        ])
    }

    private var trip: FeedRecommendation? {
        try? JSONDecoder().decode(FeedRecommendation.self, from: Data(Self.tripJson.utf8))
    }

    private var list: FeedRecommendation? {
        try? JSONDecoder().decode(FeedRecommendation.self, from: Data(Self.listJson.utf8))
    }

    private var tv: FeedRecommendation? {
        try? JSONDecoder().decode(FeedRecommendation.self, from: Data(Self.tvJson.utf8))
    }

    private var book: FeedRecommendation? {
        try? JSONDecoder().decode(FeedRecommendation.self, from: Data(Self.bookJson.utf8))
    }

    /// Nov 28 — three people on the same book on the same day, which is what
    /// stacking collapses. Built off the one mock rather than three more
    /// blocks of JSON: only the id, the name and the note differ, and those
    /// are exactly what the stack has to show changing as you page through.
    private var bookStack: [FeedRecommendation] {
        // Nov 29 — four, not three. Past three the last step out of the stack
        // is "See all 4" rather than another lap, and three could never show
        // that.
        let voices = [
            ("Menaal", "Furiously funny and then, without warning, very sad. I read it in two sittings."),
            ("JojoPH", "Took me a while to get into but so worth it by the end."),
            ("gemmahitchens", "Menaal made me buy this and she was right."),
            ("lizzieeverard", "Read it on holiday in two days flat.")
        ]
        return voices.enumerated().compactMap { index, voice in
            let json = Self.bookJson
                .replacingOccurrences(of: "\"harness-2\"", with: "\"harness-2-\(index)\"")
                .replacingOccurrences(of: "\"Kathryn\"", with: "\"\(voice.0)\"")
                .replacingOccurrences(
                    of: "Furiously funny and then, without warning, very sad. I read it in two sittings and immediately made Gemma buy it.",
                    with: voice.1
                )
            return try? JSONDecoder().decode(FeedRecommendation.self, from: Data(json.utf8))
        }
    }

    private var rec: FeedRecommendation? {
        try? JSONDecoder().decode(FeedRecommendation.self, from: Data(Self.json.utf8))
    }

    var body: some View {
        // The feed's own container, copied from FeedView: a vertical
        // ScrollView, a LazyVStack spaced by betweenCards, and page padding
        // on the stack. The bug only shows through this geometry — a card
        // rendered on its own is given exactly the width it asks for and
        // looks fine no matter how wide it insists on being.
        ScrollView {
            LazyVStack(spacing: RexSpacing.betweenCards) {
                if let rec {
                    // Nov 28 — onViewOnMap is what decides which pill a place
                    // gets, so the harness has to pass one or it renders the
                    // fallback and the map tab never appears at all.
                    RecommendationCardView(
                        rec: rec, rexCount: 3, isOnMyList: false, wanters: [],
                        onViewOnMap: { _ in },
                        presetLikes: 2
                    )
                    if let book {
                        // A book is the other half of the rule: stock art, so
                        // it keeps its thumbnail and gets no hero.
                        RecommendationCardView(
                            rec: book, rexCount: 1, isOnMyList: false, wanters: [],
                            onBookAuthorTap: { _ in },
                            presetLikes: 1
                        )
                    }
                    if let tv {
                        // The year under the title, and the stance on the
                        // strip reading "Wants to try" rather than a heart.
                        RecommendationCardView(
                            rec: tv, rexCount: 1, isOnMyList: false, wanters: []
                        )
                    }
                    if let trip {
                        // Trips, option 2 — the stops in a swipeable row
                        // with their names underneath, and "5 stops" under
                        // the title. onOpenItem is what makes a tile a
                        // button, so the harness passes one.
                        RecommendationCardView(
                            rec: trip, rexCount: 1, isOnMyList: false, wanters: [],
                            onViewTripOnMap: { _, _ in },
                            onOpenItem: { _ in },
                            presetChildren: tripStops
                        )
                    }
                    if let list {
                        // Lists, the third column — three bigger thumbnails
                        // across, still swipeable for the rest, and "7
                        // items" under the title.
                        RecommendationCardView(
                            rec: list, rexCount: 1, isOnMyList: false, wanters: [],
                            onOpenItem: { _ in },
                            presetChildren: listItems
                        )
                    }
                    if let blast {
                        // Its own colour, and the answer count in the pill
                        // slot. presetBlastResponses because the harness has
                        // no session to count request_comments with.
                        RecommendationCardView(
                            rec: blast, rexCount: 0, isOnMyList: false, wanters: [],
                            onCommentTap: {},
                            presetBlastResponses: 4
                        )
                    }
                    // Stacked reviews, option 1 — the strip underneath is
                    // drawn by the card, from what StackedFeedCard hands it.
                    StackedFeedCard(recs: bookStack, onSeeAll: { _ in }) { stacked, footer in
                        RecommendationCardView(
                            rec: stacked, rexCount: 3, isOnMyList: false, wanters: [],
                            onBookAuthorTap: { _ in },
                            stackFooter: footer
                        )
                    }
                } else {
                    Text("Mock failed to decode")
                        .font(RexFont.text(15))
                        .foregroundStyle(RexColor.destructive)
                }
            }
            .padding(.horizontal, RexSpacing.page)
            .padding(.vertical, RexSpacing.page)
        }
        .background(RexColor.background)
    }
}

/// TEMPORARY, same deal as CardLayoutHarness above — `-RexShelfHarness 1`.
///
/// Explore's shelves are behind sign-in too, so the thumbnail options could
/// not be looked at either. These are real rows from trending_items_weekly,
/// pasted rather than fetched so the tile is the only thing under test.
struct ShelfTileHarness: View {
    private struct Row: Identifiable {
        let id = UUID()
        let title: String
        let type: String
        let image: String?
        let source: String?
        let why: String
    }

    private let rows: [Row] = [
        Row(title: "Adolescence", type: "tv",
            image: "https://image.tmdb.org/t/p/w200/20i4nShZZg1g1VFHSB8xpaYM4r7.jpg",
            source: "tmdb", why: "catalogue art — kept"),
        Row(title: "Hay Barro Bowl set", type: "other",
            image: "https://prod.nordicnest.dev/assets/blobs/hay-barro-bowl-light-blue-20-cm-2-pack/595308-01_1_ProductImageMain-23b5c1f930.png",
            source: nil, why: "shop's own photo — kept"),
        Row(title: "TYCOZ - Crêperie & Oyster Bar", type: "place",
            image: "https://uhpzkbkwxcgqfxmlyktj.supabase.co/storage/v1/object/sign/rec-photos/x/y.jpg",
            source: "google", why: "Google photo in our bucket — kept"),
        Row(title: "Operation Mincemeat", type: "event",
            image: "https://uhpzkbkwxcgqfxmlyktj.supabase.co/storage/v1/object/sign/rec-photos/x/z.jpg",
            source: nil, why: "camera roll — replaced"),
        Row(title: "Car Seat Bag", type: "other",
            image: "https://uhpzkbkwxcgqfxmlyktj.supabase.co/storage/v1/object/sign/rec-photos/x/w.jpg",
            source: nil, why: "camera roll — replaced"),
        Row(title: "Cartagena, Columbia", type: "trip",
            image: nil, source: nil, why: "no picture at all"),
        Row(title: "Corfu", type: "trip", image: nil, source: nil, why: "no picture at all"),
        Row(title: "Glassette Reversible Stripe Cushion", type: "other",
            image: nil, source: nil, why: "no picture at all"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RexSpacing.lg) {
                Text("Explore tiles")
                    .font(RexFont.display(22))
                    .padding(.top, RexSpacing.xxl)
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: RexSpacing.md) {
                        ShelfTileArt(
                            art: ShelfArt.trusted(imageURL: row.image, externalSource: row.source,
                                                  title: row.title, type: row.type),
                            symbol: RexCategory(rawType: row.type).symbol
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title)
                                .font(RexFont.text(12.5, weight: .medium))
                                .lineLimit(2)
                            Text(row.why)
                                .font(RexFont.text(11))
                                .foregroundStyle(RexColor.mutedForeground)
                        }
                        Spacer(minLength: 0)
                    }
                }
                Text("Mosaic — several people")
                    .font(RexFont.text(13, weight: .medium))
                    .padding(.top, RexSpacing.md)
                ShelfTileArt(art: .mosaic([
                    "https://image.tmdb.org/t/p/w200/20i4nShZZg1g1VFHSB8xpaYM4r7.jpg",
                    "https://prod.nordicnest.dev/assets/blobs/hay-barro-bowl-light-blue-20-cm-2-pack/595308-01_1_ProductImageMain-23b5c1f930.png",
                    "https://image.tmdb.org/t/p/w200/20i4nShZZg1g1VFHSB8xpaYM4r7.jpg",
                    "https://prod.nordicnest.dev/assets/blobs/hay-barro-bowl-light-blue-20-cm-2-pack/595308-01_1_ProductImageMain-23b5c1f930.png",
                ]))
            }
            .padding(.horizontal, RexSpacing.page)
            .padding(.bottom, RexSpacing.xxl)
        }
        .background(RexColor.background)
    }
}

/// `-RexMapHarness 1` — the map with a London's worth of pins on it and no
/// session behind them. Nov 29, for the clustering rewrite: whether pins come
/// apart at a sensible zoom is not a thing anybody can read off the source,
/// and the alternative to this is shipping a build to find out.
///
/// The mock is built to be hostile in the three ways the real map is. There
/// is a dense high street where pins sit 20–60 metres apart, which is the
/// "Londis and Scotch Meats under one bubble" case; two pairs at literally the
/// same coordinate, which no zoom can separate and which should open the list
/// instead; and a scatter across the city, which is what the map looks like
/// when you open it.
struct MapLayoutHarness: View {
    /// -RexMapPins <n> to vary the crowd. The default is about what a London
    /// user has after a few months.
    private var density: Int {
        let set = UserDefaults.standard.integer(forKey: "RexMapPins")
        return set > 0 ? set : 160
    }

    /// What the last tap resolved to. The two paths out of a cluster tap look
    /// identical from outside — one zooms, one opens a list — and the list is
    /// the one that matters, because it is the only answer for pins that are
    /// at the same address and can never come apart.
    @State private var lastTap = "Tap a pin or a bubble"

    var body: some View {
        ZStack(alignment: .bottom) {
            GoogleMapView(
                places: Self.places(density: density),
                center: CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278),
                radiusMeters: 8_000,
                // -RexMapFocus 1 does what "view on map" does from a place
                // card: jump to one pin in the middle of the dense high
                // street, which is also the hardest place for it to be
                // obvious which one was meant.
                focusRequest: UserDefaults.standard.bool(forKey: "RexMapFocus")
                    ? MapFocusRequest(itemId: "parade-3", nonce: 1) : nil,
                onSelect: { lastTap = "one: \($0.title)" },
                onSelectMany: { lastTap = "list of \($0.count): "
                    + $0.map(\.title).joined(separator: ", ") }
            )
            Text(lastTap)
                .font(.system(size: 13, weight: .medium))
                .padding(10)
                .frame(maxWidth: .infinity)
                .background(.white.opacity(0.92))
                .padding(.bottom, 30)
        }
        .ignoresSafeArea()
    }

    private static func place(
        _ id: String, _ title: String, _ lat: Double, _ lng: Double, _ genre: String
    ) -> MapPlace {
        MapPlace(
            id: id, title: title, subtitle: nil, type: "place", genre: genre,
            address: nil, lat: lat, lng: lng, image_url: nil,
            recommendations: [
                MapRecStub(id: "r-" + id, rating: 8, user_id: "u1", trip_id: nil, profiles: nil)
            ]
        )
    }

    static func places(density: Int) -> [MapPlace] {
        var out: [MapPlace] = []
        let genres = ["Restaurant", "Bar", "Cafe", "Hotel", "Shop"]

        // A high street: pins along 400 metres of one road, which at the
        // zoom you actually read a neighbourhood at is a single knot.
        for i in 0..<14 {
            out.append(place(
                "high-\(i)", "High street \(i)",
                51.4975 + Double(i) * 0.00032,
                -0.1420 + Double(i) * 0.00008,
                genres[i % genres.count]
            ))
        }

        // Dec 8 — a parade: shops along one side of a street, running
        // ACROSS the screen rather than down it.
        //
        // The high street above runs north-south, which flattered the name
        // plates: they sit to the right of their pin, so a column of pins
        // never has a plate over a neighbour. A row does. "The pins just
        // disappear when you get close to them" is what that looks like, and
        // nothing in the mock could show it until this.
        for i in 0..<8 {
            out.append(place(
                "parade-\(i)", "Parade shop \(i)",
                51.5390,
                -0.1440 + Double(i) * 0.00042,
                genres[i % genres.count]
            ))
        }

        // Two pairs at exactly the same point: the restaurant and the bar
        // upstairs. These must never separate, however far you zoom, and
        // tapping them has to open the list rather than zoom forever.
        out.append(place("same-a1", "Ground floor", 51.5136, -0.1365, "Restaurant"))
        out.append(place("same-a2", "Bar upstairs", 51.5136, -0.1365, "Bar"))
        out.append(place("same-b1", "The Castle", 51.5201, -0.0975, "Bar"))
        out.append(place("same-b2", "Castle kitchen", 51.5201, -0.0975, "Restaurant"))

        // And the rest of the city, spread deterministically — no RNG, so two
        // runs are the same map and a change in the picture means a change in
        // the code.
        for i in 0..<max(0, density - 26) {
            let a = Double(i) * 2.399963
            let r = 0.004 + Double(i % 23) * 0.00196
            out.append(place(
                "city-\(i)", "Place \(i)",
                51.5074 + sin(a) * r,
                -0.1278 + cos(a) * r * 1.6,
                genres[i % genres.count]
            ))
        }
        return out
    }
}

/// TEMPORARY — `-RexHeaderHarness 1`. The Rex page's header alone, which is
/// the part of it that needs no session: band, wave and cover, at whatever
/// RexHeaderMetrics currently says. Nov 22, to check the tightened band still
/// holds the cover the way the old one did.
struct HeaderHarness: View {
    /// -RexHeaderHarness 2 shows a place instead of a book: a photograph
    /// somebody took across the band, the listing photo in the card on it.
    private var isPlace: Bool { UserDefaults.standard.bool(forKey: "RexPlaceHarness") }

    /// -RexHeaderTitle "…" to try a particular name against the cover.
    private var title: String {
        UserDefaults.standard.string(forKey: "RexHeaderTitle")
            ?? (isPlace ? "TYCOZ - Crêperie & Oyster Bar" : "Fundamentally")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if isPlace {
                    ZStack(alignment: .topTrailing) {
                        RexPhotoBand(url: "https://images.unsplash.com/photo-1414235077428-338989a2e8c0?w=900")
                        RexHeaderThumbnail(
                            url: "https://images.unsplash.com/photo-1555396273-367ea4eb4db5?w=400",
                            category: .place
                        )
                        .padding(.trailing, RexHeaderMetrics.thumbTrailing)
                        .padding(.top, RexHeaderMetrics.photoThumbTop)
                    }
                    .frame(height: RexHeaderMetrics.photoBandHeight, alignment: .top)
                    .padding(.horizontal, -16)
                    .padding(.top, -16)
                } else {
                ZStack(alignment: .topTrailing) {
                    RexBannerBand(category: .book)
                    RexHeaderThumbnail(
                        url: "https://covers.openlibrary.org/b/id/15195855-M.jpg",
                        category: .book
                    )
                    .padding(.trailing, RexHeaderMetrics.thumbTrailing)
                    .padding(.top, RexHeaderMetrics.thumbTop)
                }
                .frame(height: RexHeaderMetrics.bandHeight, alignment: .top)
                // Nov 28 — book page, option 2: only the pill sits in the
                // wave; the title and author come underneath it. Mirrors
                // ItemDetailView.header, which this is a replica of — and
                // being a replica is its one weakness, so when the real page
                // changes this has to be changed with it.
                .overlay(alignment: .topLeading) {
                    RexCategoryPill(category: .book)
                        .padding(.leading, 16)
                        .padding(.top, 14)
                }
                .padding(.horizontal, -16)
                .padding(.top, -16)
                }

                VStack(alignment: .leading, spacing: 0) {
                    if isPlace { RexCategoryPill(category: .place) }
                    // Nov 29 — the real view, not a copy of it. This used to
                    // be three hand-written Text candidates with
                    // .padding(.top, 12) under them, which is what the page
                    // looked like on 28 November and not what it has looked
                    // like since; the harness said the title sat 12 points
                    // under the band while the page had it at 36. Calling
                    // RexPageTitle means the next change to the title shows up
                    // here without anybody remembering to copy it across.
                    //
                    // -RexHeaderTitle <string> overrides the title, which is
                    // how you see where a long one lands: the short ones go up
                    // beside the cover and the long ones drop below it, and
                    // the only way to know which side of that line a title
                    // falls on is to put it in.
                    RexPageTitle(title: title)
                    // One font, one size, with the address below it.
                    Text(isPlace ? "Crêperie · 11th arrondissement" : "Nussaibah Younis")
                        .font(RexFont.text(13))
                        .foregroundStyle(RexColor.mutedForeground)
                        .padding(.top, 8)
                    if isPlace {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "mappin").font(.system(size: 12))
                            Text("8 Rue de la Roquette, 75011 Paris")
                                .font(RexFont.text(13))
                        }
                        .foregroundStyle(RexColor.mutedForeground)
                        .padding(.top, 9)
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 12)

                Text(isPlace
                     ? "A tiny crêperie off the Bastille end of Roquette, open late and almost always full. The galettes are the reason to come\u{2026}"
                     : "Nadia is an academic who's been disowned by her puritanical mother and dumped by her lover, Rosy. She de\u{2026}")
                    .font(RexFont.text(13.5))
                    .lineLimit(2)
                // Rex'd by, in the order people Rex'd it, with each person's
                // own ranking on their face where they have one. Untouched by
                // any of today's changes — it was missing from the mock, not
                // from the page.
                VStack(alignment: .leading, spacing: 6) {
                    Text("Rex\u{2019}d by 3 people")
                        .font(RexFont.text(12, weight: .semibold))
                        .foregroundStyle(RexColor.mutedForeground)
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(Array([("kathryn", "1"), ("Danny", ""), ("Menaal", "")].enumerated()),
                                id: \.offset) { _, person in
                            VStack(spacing: 4) {
                                Circle().fill(RexColor.muted).frame(width: 44, height: 44)
                                    .overlay(Text(String(person.0.prefix(1)).uppercased())
                                        .font(RexFont.text(16, weight: .semibold))
                                        .foregroundStyle(RexColor.mutedForeground))
                                    .overlay(alignment: .topLeading) {
                                        if !person.1.isEmpty {
                                            Text(person.1)
                                                .font(RexFont.text(10, weight: .bold))
                                                .foregroundStyle(RexColor.primaryForeground)
                                                .padding(4)
                                                .background(RexColor.primary, in: Circle())
                                                .offset(x: -4, y: -4)
                                        }
                                    }
                                Text(person.0)
                                    .font(RexFont.text(11))
                                    .foregroundStyle(RexColor.mutedForeground)
                            }
                        }
                    }
                }
                .padding(.top, 14)
                Text("What friends say")
                    .font(RexFont.display(20))
                    .padding(.top, 14)

                // The commentary itself — the thing the page is for.
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        HStack(spacing: 6) {
                            Circle().fill(RexColor.muted).frame(width: 24, height: 24)
                                .overlay(Text("M").font(RexFont.text(11, weight: .semibold))
                                    .foregroundStyle(RexColor.mutedForeground))
                            Text("Menaal").font(.system(size: 14, weight: .semibold))
                        }
                        Spacer()
                        Text("\u{1F44C} Rex").font(RexFont.text(12, weight: .semibold))
                            .foregroundStyle(RexColor.mutedForeground)
                    }
                    Text("\u{201C}Go for the galettes, stay for the cidre. We went twice in a weekend and I would happily have gone a third time.\u{201D}")
                        .font(RexFont.text(15))
                        .foregroundStyle(RexColor.foreground.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .background(RexColor.card)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(RexColor.border, lineWidth: 1))
                .padding(.top, 10)

                Color.clear.frame(height: 1)
            }
            .padding(16)
        }
        .background(RexColor.background)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Pinned, so a hundred reviews cannot bury it.
            HStack(spacing: RexSpacing.sm) {
                    Text("Rex it")
                        .font(RexFont.text(15, weight: .semibold))
                        .foregroundStyle(RexColor.primaryForeground)
                        .padding(.horizontal, RexSpacing.lg)
                        .frame(minHeight: 44)
                        .frame(maxWidth: .infinity)
                        .background(RexColor.primary)
                        .clipShape(Capsule())
                    HStack(spacing: 6) {
                        Image(systemName: "bookmark")
                        Text("Want to try")
                    }
                    .font(RexFont.text(14, weight: .semibold))
                    .foregroundStyle(RexColor.mutedForeground)
                    .padding(.horizontal, RexSpacing.md)
                    .frame(minHeight: 44)
                    .background(RexColor.card, in: Capsule())
                    .overlay(Capsule().stroke(RexColor.border, lineWidth: 1))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
        }
    }
}

/// Dec 17 — the comment thread, so the like button added alongside Reply can
/// be looked at without a session. Reached only with `-RexCommentHarness 1`,
/// and only in a DEBUG build.
///
/// Covers what the row has to survive: a liked comment and an unliked one, a
/// count in double figures, one of your own (which also carries the edit
/// menu), a reply indented under its parent, and a comment long enough to
/// wrap past the actions row.
struct CommentRowHarness: View {
    private static func comment(
        _ id: String, _ name: String, _ body: String,
        likes: Int = 0, liked: Bool = false, parent: String? = nil, mine: Bool = false
    ) -> RexComment {
        RexComment(
            id: id,
            body: body,
            created_at: "2026-12-17T09:00:00Z",
            user_id: mine ? (RexAPI.shared.currentUserId ?? "me") : "u-\(id)",
            profiles: RexProfile(username: name.lowercased(), display_name: name, avatar_url: nil),
            parent_id: parent,
            likeCount: likes,
            likedByMe: liked
        )
    }

    private static let comments: [RexComment] = [
        comment("1", "sophieclarke", "Agreed — the galette is the one.", likes: 3),
        comment("2", "ameliahart", "Went last week on your rec. Queue was out the door by 1pm, so go early.", likes: 12, liked: true),
        comment("3", "jordanlee", "Same.", parent: "1"),
        comment("4", "Kathryn", "Adding it to the Sunday list.", mine: true),
        comment("5", "emmahayes", "This is exactly the sort of place I would never have found on my own, and now it is the only thing I want to eat.", likes: 1),
    ]

    var body: some View {
        LikesCommentsView(
            recommendationId: "harness",
            previewComments: Self.comments
        )
        .padding(.horizontal, RexSpacing.md)
    }
}
#endif
