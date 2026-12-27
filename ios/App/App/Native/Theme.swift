import SwiftUI
import UIKit

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var rgb: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&rgb)
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}

/// Premium editorial palette — FT / Linear / Notion in feel: calm, spacious,
/// mostly neutral. Roughly 85% white and warm neutrals, 10% forest green,
/// 5% accent. Colour is used sparingly and deliberately.
///
/// Supersedes the earlier "Rex Brand Guidelines" khaki/oxblood palette below
/// this comment used to describe — full swap, not a tweak, per the spec
/// (Forest Green primary, warm white surfaces, gold reserved strictly for
/// premium/award/featured contexts, never as a general accent).
enum RexColor {
    // Brand
    static let primary = Color(hex: "173626")          // Forest Green
    static let primaryPressed = Color(hex: "10271C")   // Hover / Pressed
    static let primaryForeground = Color(hex: "FFFFFF")
    static let moss = Color(hex: "4D6B56")             // Secondary Green

    // Surfaces
    static let background = Color(hex: "F8F8F5")       // Warm White
    static let card = Color(hex: "FFFFFF")             // Pure White
    static let border = Color(hex: "E2E5DE")
    static let divider = Color(hex: "ECEEE8")

    // Text
    static let foreground = Color(hex: "1D1D1D")       // Charcoal
    static let mutedForeground = Color(hex: "666A66")  // Soft Grey
    static let placeholder = Color(hex: "9A9C98")
    static let disabled = Color(hex: "BCBEB8")

    // Status
    static let success = Color(hex: "2E7D32")
    static let warning = Color(hex: "C79A3B")
    static let destructive = Color(hex: "B44A3A")      // Error
    /// Gold — reserved for premium indicators, awards, membership and
    /// featured status (leaderboard crown, star ratings, "Hot"/"Asking"
    /// highlight badges). Per spec: never a general-purpose accent colour,
    /// so don't reach for this for anything that isn't one of those.
    static let accent = Color(hex: "C79A3B")
    static let gold = Color(hex: "C79A3B")

    /// Nov 29 — "blasts should be their own colour."
    ///
    /// A blast took the colour of whatever it was asking about, so a question
    /// about a restaurant was sea green and read as a place somebody had been
    /// to. It is not a category, it is a different kind of card.
    ///
    /// Dec 2 — "can we make the blast yellow/gold" (Phoebe). Cyan did the job
    /// of standing apart and nobody liked looking at it.
    ///
    /// Not `accent`, which is the same family and is spoken for: gold means
    /// premium, awards, membership and featured status, and a blast is none
    /// of those. This is a warmer, deeper amber — far enough from C79A3B that
    /// a blast's banner never reads as a crown or a "Hot" badge, and far
    /// enough from the category hues that it is still the only card on the
    /// feed wearing it.
    static let blast = Color(hex: "D98A1F")             // Amber

    // Badges
    static let badgeBackground = Color(hex: "EEF1EC")
    static let badgeForeground = Color(hex: "4D6B56")  // Moss

    // Kept for existing call sites; aligned to the nearest spec token.
    static let muted = Color(hex: "E2E5DE")
    static let secondary = Color(hex: "EEF1EC")
    static let secondaryForeground = Color(hex: "4D6B56")
}

/// Corner radii from the spec.
enum RexRadius {
    static let button: CGFloat = 14
    static let input: CGFloat = 14
    static let card: CGFloat = 18
    static let tag: CGFloat = 999
}

/// 4 / 8 / 12 / 16 / 24 / 32 / 48, with 20pt default page padding.
enum RexSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 48
    static let page: CGFloat = 20
    static let betweenCards: CGFloat = 16
    static let cardPadding: CGFloat = 16
}

/// Deliberately barely-there. The spec calls for subtle borders, not floating
/// cards — so the border does the work and the shadow only lifts it a little.
struct RexCardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(RexColor.card)
            .clipShape(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous)
                    .stroke(RexColor.border, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
    }
}

/// Sept 5 — feed cards carry their category's colour as a full border
/// ("option B"), rather than the thin left rail they had, which was too
/// easy to miss on a busy screen. Same card otherwise: white ground, so
/// text and photos are unaffected by whatever colour it's wearing.
struct RexColoredCardStyle: ViewModifier {
    let color: Color
    var width: CGFloat = 2

    func body(content: Content) -> some View {
        content
            .background(RexColor.card)
            .clipShape(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous)
                    .stroke(color, lineWidth: width)
            )
            .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
    }
}

extension View {
    func rexCard() -> some View { modifier(RexCardStyle()) }
    func rexCard(borderColor: Color, width: CGFloat = 2) -> some View {
        modifier(RexColoredCardStyle(color: borderColor, width: width))
    }
}

/// Primary action: forest green, white text, 14pt radius.
struct RexPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(RexColor.primaryForeground)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(configuration.isPressed ? RexColor.primaryPressed : RexColor.primary)
            .clipShape(RoundedRectangle(cornerRadius: RexRadius.button, style: .continuous))
    }
}

/// Secondary action: white with a forest-green border and label.
struct RexSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(RexColor.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(configuration.isPressed ? RexColor.badgeBackground : RexColor.card)
            .clipShape(RoundedRectangle(cornerRadius: RexRadius.button, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: RexRadius.button, style: .continuous)
                    .stroke(RexColor.primary, lineWidth: 1)
            )
    }
}

/// Ghost action: transparent background, forest-green label only — the
/// spec's third button tier, for the lowest-emphasis actions (inline
/// dismissals, "skip" links) that shouldn't compete with a real button.
struct RexGhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(RexColor.primary)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
    }
}

/// Editorial serif for headlines, system sans for everything else. Falls back
/// gracefully when the licensed display face isn't bundled.
/// Oct 13 — the rebrand's three typefaces, each with one job.
///
///   Archivo Black           titles and section heads
///   DM Sans                 everything you operate — labels, buttons, facts,
///                           navigation, longer reading
///   Cormorant Garamond It.  where a human voice is speaking: a byline, a
///                           quote, the line under a trip's name
///
/// All three are SIL Open Font License 1.1 (checked against google/fonts, and
/// Fonts/OFL.txt ships with them), so bundling them costs nothing and needs no
/// credit on screen.
///
/// `.custom(_:size:)` falls back to the system face if a file is ever missing
/// from the bundle, so a bad build loses the brand rather than the text. Sizes
/// stay literal rather than `relativeTo:` a text style: the layouts below are
/// built around specific sizes, and Dynamic Type scaling them independently
/// breaks the title/byline relationships these pages are made of.
enum RexFont {
    private enum Face {
        static let display = "ArchivoBlack-Regular"
        static let text = "DMSans-Regular"
        static let textMedium = "DMSans-Medium"
        static let textBold = "DMSans-Bold"
        static let editorial = "CormorantGaramond-Italic"
        static let editorialBold = "CormorantGaramond-SemiBoldItalic"
    }

    /// Titles and section heads. Archivo Black has one weight, so `weight` is
    /// accepted and ignored — every caller that asked for .semibold or .bold
    /// wanted "heavier than body", which this already is.
    static func display(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom(Face.display, fixedSize: size)
    }

    /// The display face as a UIFont, for the one caller that has to MEASURE
    /// text rather than draw it.
    ///
    /// Nov 29 — RexPageTitle picks its size by asking how wide the words
    /// actually are, because the alternative was guessing. Archivo Black is
    /// unusually wide and guessing was wrong by enough to put "cheesecak / e"
    /// on a page.
    static func displayUIFont(_ size: CGFloat) -> UIFont {
        UIFont(name: Face.display, size: size)
            ?? .systemFont(ofSize: size, weight: .black)
    }

    /// Navigation, buttons, forms, metadata, longer reading.
    static func text(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let face: String
        switch weight {
        case .bold, .heavy, .black, .semibold: face = Face.textBold
        case .medium: face = Face.textMedium
        default: face = Face.text
        }
        return .custom(face, fixedSize: size)
    }

    /// A human voice — a byline, a quote, a count under a name. Deliberately
    /// narrow in use: spent everywhere it stops reading as a voice and starts
    /// reading as decoration.
    static func editorial(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom(weight == .regular ? Face.editorial : Face.editorialBold, fixedSize: size)
    }

    // The guidelines' product scale, so screens stop picking sizes ad hoc.
    static let displayLarge = display(34, weight: .semibold)   // 32-40
    static let screenTitle  = text(26, weight: .bold)          // 24-28
    static let section      = text(19, weight: .bold)          // 18-20
    static let body         = text(16)                         // 15-17
    static let metadata     = text(12)                         // 12-13
}

/// Oct 13 — the painted band at the top of every item and summary page.
///
/// One per category, in the asset catalogue rather than fetched: it is the
/// first thing on screen and waiting on a network round trip to draw the
/// header is exactly the wrong trade. They are ~350KB each, which is the price
/// of the whole brand reading as hand-painted rather than as a stock gradient.
extension RexCategory {
    var bannerImageName: String { "RexBanner-\(rawValue)" }
}

enum RexCategory: String, Codable, CaseIterable {
    case place, trip, book, movie, tv, podcast, recipe, event, other, list

    /// Oct 9 — "this should read add an other."
    ///
    /// The title was "Add a " plus the lowercased label, which gives "Add a
    /// other" and "Add a event". Both read as a typo rather than a rule, and
    /// one of them is on screen every time somebody adds something that isn't
    /// a place.
    ///
    /// TV is the exception a vowel check can't get right on its own: the
    /// letter is a consonant, the way it's said is not, and "a TV" is what
    /// anybody would write.
    var withArticle: String {
        let name = self == .tv ? "TV show" : label.lowercased()
        if self == .tv { return "a \(name)" }
        let article = "aeiou".contains(name.lowercased().first ?? "x") ? "an" : "a"
        return "\(article) \(name)"
    }

    var label: String {
        switch self {
        case .place: return "Place"
        case .trip: return "Trip"
        case .book: return "Book"
        case .movie: return "Movie"
        case .tv: return "TV"
        case .podcast: return "Podcast"
        case .recipe: return "Recipe"
        case .event: return "Event"
        case .other: return "Other"
        case .list: return "List"
        }
    }

    /// TestFlight feedback (Aug 27): "The titles of these categories (eg
    /// Book or Place) should be pluralised (ie Books or Places)" — but
    /// only where the label is naming a GROUP (a filter chip: "show me
    /// Books"), not where it's naming ONE item's type (a card badge
    /// reading "BOOK", "Add a book"). `label` stays singular for those;
    /// this is the filter-chip-only variant. TV/Other/List already read
    /// fine unpluralized as a category name, so those pass through.
    var pluralLabel: String {
        switch self {
        case .place: return "Places"
        case .trip: return "Trips"
        case .book: return "Books"
        case .movie: return "Movies"
        case .tv: return "TV"
        case .podcast: return "Podcasts"
        case .recipe: return "Recipes"
        case .event: return "Events"
        case .other: return "Other"
        case .list: return "Lists"
        }
    }

    var symbol: String {
        switch self {
        case .place: return "mappin.circle"
        case .trip: return "bag"
        case .book: return "book"
        case .movie: return "film"
        case .tv: return "tv"
        case .podcast: return "mic"
        case .recipe: return "fork.knife"
        case .event: return "ticket"
        // Nov 22 — was "sparkles". Sparkles has become the universal mark
        // for "generated by AI", and "Other" is the one category that is
        // emphatically a person's own find. A tag reads as a thing somebody
        // labelled, which is what the catch-all actually is.
        case .other: return "tag"
        case .list: return "list.bullet.rectangle"
        }
    }

    /// Nov 9 — "can we make this look a bit nicer?", about a sheet of six
    /// collections all wearing the same notebook.
    ///
    /// They were identical because a collection made from the quick "New
    /// collection" box has no emoji — only NewCollectionView's picker ever
    /// set one — so every row fell back to the same default. The sheet was
    /// fine; it had nothing to draw. A collection's type is already known,
    /// so this is what it falls back to instead, and six notebooks become a
    /// plate, a book, a pin and so on without anybody picking anything.
    var emoji: String {
        switch self {
        case .place: return "\u{1F4CD}"    // round pushpin
        case .trip: return "\u{2708}\u{FE0F}"
        case .book: return "\u{1F4DA}"
        case .movie: return "\u{1F3AC}"
        case .tv: return "\u{1F4FA}"
        case .podcast: return "\u{1F3A7}"
        case .recipe: return "\u{1F373}"
        case .event: return "\u{1F3AB}"
        case .other: return "\u{1F3F7}\u{FE0F}"   // label — see symbol above, was sparkles
        case .list: return "\u{1F4D2}"
        }
    }

    /// One colour per category — Add-a-Rex's category picker (a left
    /// accent bar per card, icon+label tinted to match) and, more subtly,
    /// the feed itself. Distinct enough to tell apart across a 2-column
    /// grid at a glance; picked to sit comfortably alongside the brand's
    /// own forest green rather than competing with it as a second accent.
    /// Sept 5 — matched to Kathryn's own palette (the reference picker
    /// screenshot), replacing the set I'd picked. Read off that image
    /// rather than sampled from the file, so they're close rather than
    /// provably identical.
    var tintColor: Color {
        switch self {
        case .place: return Color(hex: "4E9A94")   // sea green
        case .trip: return Color(hex: "E2703A")    // orange
        case .book: return Color(hex: "3B7DD8")    // blue
        case .movie: return Color(hex: "C061C0")   // orchid
        case .tv: return Color(hex: "E63329")      // red
        // Sept 5 — these two were the navy and maroon straight off the
        // reference image. At 2px on a white card (the full-border card
        // treatment) both read as "just a dark border" rather than as a
        // colour, so they're lifted a couple of steps. Same hue, more
        // light — they still sit as the dark blue and the dark red of the
        // set, they just carry now.
        case .podcast: return Color(hex: "2E5AA8") // navy, lifted
        case .recipe: return Color(hex: "5A7233")  // olive
        case .event: return Color(hex: "E0A020")   // gold
        case .other: return Color(hex: "B03050")   // maroon, lifted
        // Not in the reference image, which has no List tile — picked to
        // sit alongside the rest without colliding with any of them.
        case .list: return Color(hex: "7A6A9E")    // muted violet
        }
    }

    /// The illustrated Rex mascot to show wherever an item has no real
    /// thumbnail — Kathryn's own drawings, one per category. place/event
    /// got their own (Aug 28) — map-reading and VIP-lanyard Rex — so
    /// they no longer share the generic "other" drawing.
    var placeholderImageName: String {
        switch self {
        case .place: return "RexPlaceholderPlace"
        case .event: return "RexPlaceholderEvent"
        case .other: return "RexPlaceholderOther"
        case .trip: return "RexPlaceholderTrip"
        case .book: return "RexPlaceholderBook"
        case .movie: return "RexPlaceholderMovie"
        case .tv: return "RexPlaceholderTV"
        case .podcast: return "RexPlaceholderPodcast"
        case .recipe: return "RexPlaceholderRecipe"
        case .list: return "RexPlaceholderList"
        }
    }

    init(rawType: String?) {
        self = RexCategory(rawValue: rawType ?? "other") ?? .other
    }
}

/// What kind of list it is — the genre picked on the "Import from doc"
/// screen, stored the same way every other category's subcategory already
/// is (items.genre). "Other" last, same convention as every other array
/// below.
let rexListKinds: [String] = ["Book", "Place", "Trip", "Film & TV", "Recipe", "Mixed", "Other"]

/// Subcategories per category, mirroring src/lib/categories.ts. Stored
/// comma-separated in items.genre.
/// Oct 5 — "for each category, please propose a sensible list of sub
/// categories … at the moment they don't make any sense, for example
/// 'mujeres en china' is the third subcategory when you filter by books."
///
/// These are now taken from the catalogues Rex actually reads, rather than
/// guessed: films and TV are TMDB's own genre lists verbatim, podcasts are
/// Apple's top-level categories, places follow what Google returns as a
/// primary type, and books follow the shape Goodreads and BISAC share. That
/// matters because every item arriving from a catalogue carries that
/// catalogue's words — so a list built from the same vocabulary can absorb
/// them (see rexNormalisedGenres) instead of accumulating library index terms
/// beside them.
///
/// Recipes, trips and events have no catalogue behind them, so those stay as
/// written: there is nothing to reconcile with.
let rexSubcategories: [RexCategory: [String]] = [
    // Google's primaryTypeDisplayName leads with cuisine ("European
    // Restaurant", "Thai Restaurant", "Cocktail Bar"), which is too fine to
    // filter by and would give one chip per cuisine. These are the shapes
    // those collapse into — see rexNormalisedGenres.
    //
    // Sept 15 — "Don't think private dining should be so far up the list as
    // it's so niche. Restaurant, pub, cafe etc." Everyday first, niche last.
    .place: ["Restaurant", "Pub", "Bar", "Café", "Bakery", "Accommodation",
             "Shop", "Museum & gallery", "Outdoors", "Activity",
             "Beauty & spa", "For kids", "Other"],
    .trip: ["City break", "Beach", "Road trip", "Countryside", "Ski", "Adventure",
            "Family", "Weekend away", "Honeymoon", "Work trip", "For kids", "Other"],
    .recipe: ["Salad", "Soup", "Pasta", "Rice & grains", "Meat", "Fish & seafood",
              "Vegetarian", "Vegan", "Breakfast", "Dessert", "Baking", "Snack",
              "Drink", "Sauce & dressing", "For kids", "Other"],
    // Fiction and Non-fiction first because they are the division people
    // actually browse by; the rest follow the genres Goodreads and BISAC
    // agree on.
    // Oct 5 — Kathryn's own list, in her order: the seven fiction genres
    // first, then the five non-fiction ones. "One level below fiction" was
    // the ask, and these are the shelves people actually browse by.
    //
    // The ones after them are kept rather than chosen: Poetry, Cookery and
    // the rest were already here and nothing asked for them to go. Fiction
    // and Non-fiction come last on purpose — a book the catalogue only
    // classifies broadly still needs somewhere to sit, but leading with them
    // is what produced a row with Fiction and nothing else.
    .book: ["Fantasy", "Science fiction", "Romance", "Mystery",
            "Thriller & suspense", "Historical fiction", "Horror",
            "Biography & memoir", "Self-help", "History", "True crime",
            "Essays & journalism",
            "Literary fiction", "Poetry", "Cookery", "Travel", "Business",
            "Science", "Young adult", "For kids",
            "Fiction", "Non-fiction", "Other"],
    // TMDB's film genres, in their words so they map one to one — except
    // "Science Fiction", which is written the way people say it.
    .movie: ["Action", "Adventure", "Animation", "Comedy", "Crime",
             "Documentary", "Drama", "Family", "Fantasy", "History", "Horror",
             "Music", "Mystery", "Romance", "Sci-fi", "Thriller", "War",
             "Western", "For kids", "Other"],
    // TMDB's television genres, same reasoning.
    .tv: ["Action & adventure", "Animation", "Comedy", "Crime", "Documentary",
          "Drama", "Family", "Mystery", "News", "Reality", "Sci-fi & fantasy",
          "Soap", "Talk", "War & politics", "Western", "Sport", "For kids", "Other"],
    // Apple Podcasts' top-level categories, which is what every podcast
    // directory keys off.
    .podcast: ["Arts", "Business", "Comedy", "Education", "Fiction",
               "Health & fitness", "History", "Leisure", "Music", "News",
               "Science", "Society & culture", "Sport", "Technology",
               "True crime", "TV & film", "For kids", "Other"],
    .event: ["Concert", "Exhibition", "Theatre", "Comedy", "Sport", "Talk",
             "Festival", "Film", "For kids", "Other"],
    .other: ["Product", "Gadget", "App", "Newsletter", "Video", "Article", "Game",
             "Tradesperson", "Beauty", "Gardener", "Cleaner", "Childcare",
             "Health & fitness", "Other service", "Hidden gem", "For kids", "Other"],
]

/// Turns whatever a catalogue called something into our own words, dropping
/// anything that doesn't correspond.
///
/// This is the half that actually fixes "mujeres en china". The filter row
/// only offering curated values stops the nonsense being *shown*; this stops
/// it being *stored*, so an item's own card says "Fiction" rather than a
/// library index term, and two copies of the same genre under different names
/// stop existing.
///
/// Deliberately conservative: a string that doesn't map is dropped rather than
/// guessed at. An unfiled item is a small loss; one filed under the wrong
/// genre is a wrong answer that looks right.
/// Oct 7 — "for restaurants, please can we have a sub-sub-category filter…
/// they should be types of food."
///
/// Kathryn's list, in her order. A level below "Restaurant", which is where
/// rexSubcategories stops: Google's primaryTypeDisplayName leads with the
/// cuisine ("Thai Restaurant", "Cantonese restaurant") and that is collapsed
/// away into the shape, because one chip per cuisine would be unfilterable.
/// This puts the cuisine back as its own, smaller vocabulary.
///
/// Stored in the same items.genre string as the shape, comma-separated, so a
/// place reads "Restaurant, Italian" — which is also how "things can belong to
/// two sub-sub-categories" works without any new column: "Restaurant, Italian,
/// Spanish" is already a legal value.
let rexCuisines: [String] = [
    "Italian", "Japanese", "Mexican", "Thai", "Vietnamese", "Chinese",
    "Indian", "Mediterranean", "Middle Eastern", "French", "American",
    "Spanish", "British",
]

/// What Google actually calls these, mapped onto the thirteen above.
///
/// Deliberately conservative, the same rule rexNormalisedGenres follows: a
/// term that isn't clearly one of ours is dropped rather than guessed at. An
/// untagged restaurant is a small loss; a Korean place filed under Chinese is
/// a wrong answer that looks right, so Korean, Caribbean, Greek-as-its-own-
/// thing and the rest simply don't map until the list grows to hold them.
let rexCuisineSynonyms: [String: String] = [
    // Italian
    "pizza": "Italian", "pizzeria": "Italian", "trattoria": "Italian",
    "osteria": "Italian", "pasta": "Italian", "sicilian": "Italian",
    "neapolitan": "Italian", "tuscan": "Italian",
    // Japanese
    "sushi": "Japanese", "ramen": "Japanese", "izakaya": "Japanese",
    "yakitori": "Japanese", "teppanyaki": "Japanese", "donburi": "Japanese",
    // Mexican
    "taco": "Mexican", "tacos": "Mexican", "taqueria": "Mexican",
    "burrito": "Mexican", "tex mex": "Mexican", "tex-mex": "Mexican",
    // Chinese — the regional cuisines of China, which Google names directly.
    "cantonese": "Chinese", "szechuan": "Chinese", "sichuan": "Chinese",
    "hunan": "Chinese", "dim sum": "Chinese", "dumpling": "Chinese",
    "shanghainese": "Chinese", "taiwanese": "Chinese",
    // Indian
    "curry": "Indian", "punjabi": "Indian", "south indian": "Indian",
    "north indian": "Indian", "tandoori": "Indian", "balti": "Indian",
    // Vietnamese / Thai
    "pho": "Vietnamese", "banh mi": "Vietnamese",
    "thai": "Thai",
    // Mediterranean — the countries nobody disputes belong to it.
    "greek": "Mediterranean", "cypriot": "Mediterranean",
    "sardinian": "Mediterranean",
    // Middle Eastern
    "lebanese": "Middle Eastern", "persian": "Middle Eastern",
    "iranian": "Middle Eastern", "turkish": "Middle Eastern",
    "israeli": "Middle Eastern", "falafel": "Middle Eastern",
    "shawarma": "Middle Eastern", "mezze": "Middle Eastern",
    // French
    "bistro": "French", "brasserie": "French", "patisserie": "French",
    "creperie": "French", "crêperie": "French",
    // American
    "burger": "American", "hamburger": "American", "steakhouse": "American",
    "barbecue": "American", "bbq": "American", "diner": "American",
    "soul food": "American", "new american": "American",
    // Spanish
    "tapas": "Spanish", "basque": "Spanish", "catalan": "Spanish",
    "paella": "Spanish",
    // British
    "fish and chips": "British", "fish & chips": "British",
    "sunday roast": "British", "modern british": "British",
    "english": "British", "scottish": "British", "welsh": "British",
]

/// Oct 14 — "type of food are all countries or regions, but would it be good
/// to break it down also by steak, pizza, burger etc."
///
/// A dish is a different question from a cuisine, and the one people actually
/// go out asking. "Where's good for pizza" has an answer; "where's good for
/// Italian" is a different and vaguer one, and a steak is not a cuisine at
/// all — the three examples she gave sit under American, French and British
/// depending on the restaurant, which is exactly why collapsing them into a
/// country loses them.
///
/// Stored the same way, in the same comma-separated genre string, so a place
/// reads "Restaurant, Italian, Pizza" with no new column — the same trick the
/// cuisines use. Kept short on purpose: this is a vocabulary for finding
/// somewhere to eat tonight, not a menu.
let rexDishes: [String] = [
    "Pizza", "Burgers", "Steak", "Sushi", "Tacos", "Curry", "Ramen",
    "Pasta", "Dumplings", "Seafood", "Fried chicken", "Barbecue",
    "Sandwiches", "Brunch", "Small plates", "Pastries",
]

/// What Google calls these, mapped onto the sixteen above. Same conservative
/// rule as the cuisines: a term that isn't clearly one of ours is dropped
/// rather than guessed at.
let rexDishSynonyms: [String: String] = [
    "pizzeria": "Pizza", "neapolitan": "Pizza",
    "hamburger": "Burgers", "burger": "Burgers",
    "steakhouse": "Steak", "churrascaria": "Steak", "asador": "Steak",
    "sushi": "Sushi", "omakase": "Sushi", "sashimi": "Sushi",
    "taco": "Tacos", "taqueria": "Tacos",
    "curry": "Curry", "balti": "Curry", "tandoori": "Curry",
    "ramen": "Ramen", "noodle": "Ramen", "noodles": "Ramen",
    "pasta": "Pasta", "trattoria": "Pasta", "osteria": "Pasta",
    "dumpling": "Dumplings", "dim sum": "Dumplings", "gyoza": "Dumplings",
    "seafood": "Seafood", "oyster": "Seafood", "fish and chips": "Seafood",
    "fish & chips": "Seafood", "crab": "Seafood", "lobster": "Seafood",
    "fried chicken": "Fried chicken", "chicken wings": "Fried chicken",
    "barbecue": "Barbecue", "bbq": "Barbecue", "smokehouse": "Barbecue",
    "yakitori": "Barbecue", "korean bbq": "Barbecue",
    "sandwich": "Sandwiches", "deli": "Sandwiches", "banh mi": "Sandwiches",
    "bagel": "Sandwiches", "sub": "Sandwiches",
    "brunch": "Brunch", "breakfast": "Brunch", "pancake": "Brunch",
    "tapas": "Small plates", "mezze": "Small plates", "izakaya": "Small plates",
    "small plates": "Small plates",
    "patisserie": "Pastries", "bakery": "Pastries", "creperie": "Pastries",
    "crêperie": "Pastries", "pastry": "Pastries", "croissant": "Pastries",
]

/// The dishes inside a stored genre string, in the order above.
func rexDishesIn(_ genre: String?) -> [String] {
    let parts = Set(splitGenres(genre).map { $0.lowercased() })
    return rexDishes.filter { parts.contains($0.lowercased()) }
}

/// Reads dishes out of whatever Google called the place — the dish twin of
/// rexCuisineFrom, and run alongside it rather than instead: a pizzeria is
/// both Italian and Pizza, and losing either loses a way of finding it.
func rexDishFrom(_ raw: String?) -> [String] {
    var out: [String] = []
    for piece in (raw ?? "").split(separator: ",") {
        let term = piece.trimmingCharacters(in: .whitespaces).lowercased()
        guard !term.isEmpty else { continue }
        if let exact = rexDishes.first(where: { $0.lowercased() == term }) {
            if !out.contains(exact) { out.append(exact) }
            continue
        }
        for (needle, dish) in rexDishSynonyms where termContainsWord(term, needle) {
            if !out.contains(dish) { out.append(dish) }
        }
    }
    // Same cap as the cuisines: past two the tags stop meaning anything and
    // the card has nowhere to put them.
    return Array(out.prefix(2))
}

/// The cuisines inside a stored genre string, in the order Kathryn listed
/// them rather than the order they happen to be stored in.
func rexCuisinesIn(_ genre: String?) -> [String] {
    let parts = Set(splitGenres(genre).map { $0.lowercased() })
    return rexCuisines.filter { parts.contains($0.lowercased()) }
}

/// A genre string with its cuisines taken out — the place's shape on its own,
/// for anywhere that wants "Restaurant" without "Restaurant, Italian".
func rexGenreWithoutCuisines(_ genre: String?) -> [String] {
    let food = Set((rexCuisines + rexDishes).map { $0.lowercased() })
    return splitGenres(genre).filter { !food.contains($0.lowercased()) }
}

/// Reads a cuisine out of whatever Google called the place. Used both when
/// something is added and by the backfill for everything already saved.
func rexCuisineFrom(_ raw: String?) -> [String] {
    var out: [String] = []
    for piece in (raw ?? "").split(separator: ",") {
        let term = piece.trimmingCharacters(in: .whitespaces).lowercased()
        guard !term.isEmpty else { continue }
        if let exact = rexCuisines.first(where: { $0.lowercased() == term }) {
            if !out.contains(exact) { out.append(exact) }
            continue
        }
        // Whole words only, so "american" matches "New American Restaurant"
        // but "pan-asian" doesn't quietly become anything.
        for (needle, cuisine) in rexCuisineSynonyms where termContainsWord(term, needle) {
            if !out.contains(cuisine) { out.append(cuisine) }
        }
        for cuisine in rexCuisines where termContainsWord(term, cuisine.lowercased()) {
            // "Latin American" is not American, and Google uses it. The one
            // place a cuisine's own name means something else.
            if cuisine == "American", term.contains("latin") { continue }
            if !out.contains(cuisine) { out.append(cuisine) }
        }
    }
    // Two is the most anywhere honestly is; past that the tags stop meaning
    // anything and the card has nowhere to put them.
    return Array(out.prefix(2))
}

func rexNormalisedGenres(_ raw: String?, for category: RexCategory) -> String? {
    let curated = rexSubcategories[category] ?? []
    guard !curated.isEmpty else { return raw }

    var out: [String] = []
    for piece in (raw ?? "").split(separator: ",") {
        let term = piece.trimmingCharacters(in: .whitespaces).lowercased()
        guard !term.isEmpty else { continue }

        // Already one of ours, whatever the casing.
        if let exact = curated.first(where: { $0.lowercased() == term }) {
            if !out.contains(exact) { out.append(exact) }
            continue
        }
        if let mapped = rexGenreSynonyms[term] ?? rexGenreByWord(term, in: curated),
           curated.contains(mapped) {
            if !out.contains(mapped) { out.append(mapped) }
            continue
        }
        // Oct 5 — a catalogue heading is often a phrase with the genre inside
        // it rather than the genre on its own: "Fiction, thrillers, suspense",
        // "Biography & Autobiography / Personal Memoirs", "English detective
        // and mystery stories". Matching an exact string finds none of those,
        // which is why only Fiction survived. Look for the genre words inside
        // the heading instead.
        for (needle, option) in rexGenreNeedles where curated.contains(option) {
            guard termContainsWord(term, needle) else { continue }
            // "non-fiction" must not also register as "fiction".
            if needle == "fiction", termContainsWord(term, "non fiction") || term.contains("nonfiction") { continue }
            if !out.contains(option) { out.append(option) }
        }
    }
    // The broad ones last, so a chip row reads "Thriller, Fiction" rather than
    // burying the useful half under the obvious one.
    let broad = ["Fiction", "Non-fiction"]
    out.sort { a, b in
        let aBroad = broad.contains(a), bBroad = broad.contains(b)
        return aBroad == bBroad ? false : !aBroad
    }

    // Oct 7 — the cuisine, kept rather than collapsed away. Google leads with
    // it ("Thai Restaurant", "Cantonese restaurant") and the loop above throws
    // it out, because "Thai" is not one of the place shapes. Appended after
    // the shape, so a card reads "Restaurant, Thai" — the shape first, because
    // that is what the map colours by and what the eye wants first.
    if category == .place {
        for cuisine in rexCuisineFrom(raw) where !out.contains(cuisine) {
            out.append(cuisine)
        }
        // Oct 14 — and the dish, for the same reason one step down. A
        // pizzeria is Italian and it is pizza, and "where's good for pizza"
        // is the question people actually ask.
        for dish in rexDishFrom(raw) where !out.contains(dish) {
            out.append(dish)
        }
    }

    return out.isEmpty ? nil : out.prefix(5).joined(separator: ", ")
}

/// Whether a heading contains this genre as whole words, so "history" matches
/// "world history" but not "prehistoric".
private func termContainsWord(_ term: String, _ needle: String) -> Bool {
    let padded = " " + term.replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression) + " "
    return padded.contains(" " + needle + " ")
}

/// Words that give a heading away, and what they mean in our vocabulary.
/// Ordered specific-before-broad only for readability; the matching is a set.
private let rexGenreNeedles: [(String, String)] = [
    ("thriller", "Thriller & suspense"), ("thrillers", "Thriller & suspense"),
    ("suspense", "Thriller & suspense"),
    ("mystery", "Mystery"), ("mysteries", "Mystery"), ("detective", "Mystery"),
    ("true crime", "True crime"),
    ("crime", "Mystery"),
    ("essays", "Essays & journalism"), ("journalism", "Essays & journalism"),
    ("reportage", "Essays & journalism"),
    ("horror", "Horror"), ("ghost stories", "Horror"),
    ("science fiction", "Science fiction"), ("sci fi", "Science fiction"),
    // Books and films name the same genres differently — TMDB says "Sci-fi"
    // and "Thriller" where the book list says "Science fiction" and "Thriller
    // & suspense". Both spellings are listed, and the loop only takes the one
    // that exists in the category being filed, so each gets its own word.
    ("science fiction", "Sci-fi"), ("sci fi", "Sci-fi"),
    ("thriller", "Thriller"), ("thrillers", "Thriller"),
    ("mystery", "Mystery"), ("crime", "Crime"),
    ("fantasy", "Fantasy"),
    ("romance", "Romance"), ("love stories", "Romance"),
    ("historical fiction", "Historical fiction"),
    ("biography", "Biography & memoir"), ("autobiography", "Biography & memoir"),
    ("memoir", "Biography & memoir"), ("memoirs", "Biography & memoir"),
    ("history", "History"),
    ("business", "Business"), ("economics", "Business"),
    ("science", "Science"), ("nature", "Science"),
    ("self help", "Self-help"), ("personal growth", "Self-help"),
    ("poetry", "Poetry"), ("poems", "Poetry"),
    ("cooking", "Cookery"), ("cookery", "Cookery"), ("cookbooks", "Cookery"),
    ("travel", "Travel"),
    ("young adult", "Young adult"),
    ("juvenile", "For kids"), ("children", "For kids"), ("picture books", "For kids"),
    ("literary", "Literary fiction"),
    ("fiction", "Fiction"),
    ("nonfiction", "Non-fiction"),
    // Film and TV headings travel the same way.
    ("documentary", "Documentary"), ("comedy", "Comedy"), ("drama", "Drama"),
    ("animation", "Animation"), ("western", "Western"),
    ("adventure", "Adventure"), ("action", "Action"), ("war", "War"),
    ("music", "Music"),
]

/// A term that ends in one of ours — "european restaurant", "cocktail bar",
/// "coffee shop" — belongs to it. Google's place types are built this way, so
/// one rule covers almost all of them without listing every cuisine on earth.
private func rexGenreByWord(_ term: String, in curated: [String]) -> String? {
    for option in curated where option != "Other" {
        let word = option.lowercased()
        if term.hasSuffix(" \(word)") || term.hasPrefix("\(word) ") { return option }
    }
    return nil
}

/// The ones a rule can't reach: different words for the same thing.
private let rexGenreSynonyms: [String: String] = [
    // Films and TV
    "science fiction": "Science fiction",
    "sci-fi & fantasy": "Sci-fi & fantasy",
    "action & adventure": "Action & adventure",
    "war & politics": "War & politics",
    "kids": "For kids",
    "children": "For kids",
    "children's": "For kids",
    "tv movie": "Other",
    // Places — Google's own vocabulary
    "cafe": "Café",
    "coffee shop": "Café",
    "coffee": "Café",
    "cocktail bar": "Bar",
    "wine bar": "Bar",
    "night club": "Bar",
    "hotel": "Accommodation",
    "lodging": "Accommodation",
    "bed & breakfast": "Accommodation",
    "guest house": "Accommodation",
    "art gallery": "Museum & gallery",
    "museum": "Museum & gallery",
    "park": "Outdoors",
    "national park": "Outdoors",
    "hiking area": "Outdoors",
    "beach": "Outdoors",
    "scenic spot": "Outdoors",
    "tourist attraction": "Activity",
    "spa": "Beauty & spa",
    "beauty salon": "Beauty & spa",
    "hair salon": "Beauty & spa",
    "store": "Shop",
    "food": "Restaurant",
    "point of interest": "Other",
    // Books
    "nonfiction": "Non-fiction",
    "non fiction": "Non-fiction",
    "juvenile fiction": "For kids",
    "juvenile nonfiction": "For kids",
    "biography": "Biography & memoir",
    "memoir": "Biography & memoir",
    "autobiography": "Biography & memoir",
    "detective and mystery stories": "Mystery",
    "mystery": "Mystery",
    "crime": "Mystery",
    "thrillers": "Thriller & suspense",
    "cooking": "Cookery",
    "self-help": "Self-help",
    "young adult fiction": "Young adult",
    // Podcasts
    "society & culture": "Society & culture",
    "health & fitness": "Health & fitness",
    "tv & film": "TV & film",
    "sports": "Sport",
    "technology": "Technology",
    "true crime": "True crime",
    "kids & family": "For kids",
]

/// All categories in the order the web app shows them. .list is native
/// -only (no web equivalent yet) — placed next to .trip since it's built
/// the same way structurally (one parent Rex, items linked underneath).
let rexAllCategories: [RexCategory] = [
    .place, .trip, .list, .book, .movie, .tv, .podcast, .recipe, .event, .other,
]

/// Oct 14 — "you should also have a search bar on your profile / friends
/// profiles."
///
/// The same pill that sits above Collections, pulled out so a profile gets
/// it without a seventh hand-rolled copy. Rounded field, leading glass,
/// a clear button once there's something to clear.
struct RexInlineSearchField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: RexSpacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15))
                .foregroundStyle(RexColor.placeholder)
            TextField(placeholder, text: $text)
                .font(RexFont.text(15))
                .foregroundStyle(RexColor.foreground)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(RexColor.placeholder)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, RexSpacing.lg)
        .frame(height: 42)
        .background(RexColor.card)
        .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                .stroke(RexColor.border, lineWidth: 1)
        )
    }
}

/// Wrapping row of multi-select chips, used for subcategories.
struct FlowChips: View {
    let options: [String]
    @Binding var selected: Set<String>
    /// Offer a free-text chip for anything the fixed list doesn't cover.
    var allowsCustom: Bool = true

    @State private var addingCustom = false
    @State private var customText = ""
    @FocusState private var customFocused: Bool

    /// Anything chosen that isn't one of the suggestions — someone's own word,
    /// kept visible so it can be unpicked like the rest.
    private var customChosen: [String] {
        selected.subtracting(options).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RexSpacing.sm) {
            chipRow

            if addingCustom {
                HStack(spacing: RexSpacing.sm) {
                    TextField("Your own — e.g. Wine bar", text: $customText)
                        .font(RexFont.text(14))
                        .focused($customFocused)
                        .submitLabel(.done)
                        .onSubmit { commitCustom() }
                        .padding(.horizontal, RexSpacing.md)
                        .frame(height: 40)
                        .background(RexColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                                .stroke(RexColor.primary, lineWidth: 1)
                        )
                    Button("Add") { commitCustom() }
                        .font(RexFont.text(14, weight: .semibold))
                        .foregroundStyle(RexColor.primary)
                        .disabled(customText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func commitCustom() {
        let value = customText.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        selected.insert(value)
        customText = ""
        addingCustom = false
        customFocused = false
    }

    private var chipRow: some View {
        // A horizontal scroller keeps this predictable on narrow screens
        // without needing a custom wrapping layout.
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: RexSpacing.sm) {
                ForEach(options + customChosen, id: \.self) { option in
                    let isOn = selected.contains(option)
                    Button {
                        if isOn { selected.remove(option) } else { selected.insert(option) }
                    } label: {
                        Text(option)
                            .font(RexFont.text(13, weight: isOn ? .semibold : .regular))
                            .foregroundStyle(isOn ? RexColor.primaryForeground : RexColor.mutedForeground)
                            .padding(.horizontal, RexSpacing.md)
                            .padding(.vertical, 7)
                            .background(isOn ? RexColor.primary : RexColor.card)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(isOn ? RexColor.primary : RexColor.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }

                if allowsCustom && !addingCustom {
                    Button {
                        addingCustom = true
                        customFocused = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                            Text("Add your own").font(RexFont.text(13))
                        }
                        .foregroundStyle(RexColor.mutedForeground)
                        .padding(.horizontal, RexSpacing.md)
                        .padding(.vertical, 7)
                        .overlay(
                            Capsule().stroke(RexColor.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 1)
        }
    }
}

/// Turns bare URLs in free text into tappable links.
///
/// People paste booking links, menus and articles into notes; as plain Text
/// those were dead. AttributedString's link attribute makes them open without
/// us having to parse or re-render the surrounding text.
/// Oct 14 — "please can we embed the links as hyperlinks that you can then
/// click on", and then: hyperlinking *selected words*.
///
/// Two kinds of link now live in what people type. An address somebody pasted,
/// which NSDataDetector finds, and words somebody deliberately linked, which
/// are stored as markdown — [Ultra Violette](https://…). Markdown is the
/// storage because it is plain text: it survives a database column, an edit on
/// the web, a copy into a message, and it degrades to something readable
/// rather than to mojibake if anything ever fails to parse it.
///
/// Markdown is resolved first, and the address it carries is removed from what
/// the detector then sees — otherwise the URL inside the parentheses would be
/// found a second time and printed beside the words it was meant to hide
/// behind.
private let markdownLink = try? NSRegularExpression(
    pattern: #"\[([^\]\n]{1,120})\]\((https?://[^\s)]{1,500})\)"#
)

/// Nov 7 — both kinds in one expression, because they have to be found in one
/// pass. linkified() rewrites the text as it goes, and a range measured in the
/// original string means nothing in the rewritten one, so markdown cannot be
/// resolved first and addresses second the way it used to be.
///
/// The markdown alternative comes first so that the address inside a
/// [words](url) is consumed as part of it, rather than being matched again by
/// the bare alternative and printed beside the words it was meant to hide
/// behind.
/// `\u{...}` is not an escape inside a Swift raw string, so writing the curly
/// quotes that way handed ICU a literal backslash-u and the whole pattern
/// silently failed to compile — try? returned nil and nothing was linked at
/// all. Plain quotes only; a smart quote against a URL is rare enough to live
/// with, and a pattern that compiles beats one that covers more and doesn't.
private let linkPattern = try? NSRegularExpression(
    pattern: #"\[([^\]\n]{1,120})\]\((https?://[^\s)]{1,500})\)"#
        + #"|https?://[^\s<>"']{1,2000}"#
)

/// Trailing punctuation a URL at the end of a sentence picks up but does not
/// own. NSDataDetector used to do this for us; the single pass has to do it
/// by hand. Brackets are included because "(see https://x.com/y)" is common
/// and the closing one is not part of the address.
private func trimmingTrailingPunctuation(_ candidate: String) -> String {
    var trimmed = Substring(candidate)
    while let last = trimmed.last, ".,;:!?\u{201D}\")]}>".contains(last) {
        // (This string is not a regex, so \u{...} is a real escape here.)
        // A closing bracket is only punctuation if nothing opened it inside
        // the address — Wikipedia's URLs genuinely end in one.
        if last == ")", trimmed.filter({ $0 == "(" }).count >= trimmed.filter({ $0 == ")" }).count {
            break
        }
        trimmed = trimmed.dropLast()
    }
    return String(trimmed)
}

/// Oct 14 — the same markdown, flattened to its words, for the places that
/// show a snippet of somebody's text as plain characters. A notification read
/// `kathryn replied to your blast: "[Greenpan](https://greenpan.com)"`, which
/// is the raw source of a link rather than the link — the one place the
/// hyperlink work leaked out of the views that render it.
func plainLinkText(_ text: String) -> String {
    guard let markdownLink else { return text }
    let ns = text as NSString
    return markdownLink.stringByReplacingMatches(
        in: text,
        range: NSRange(location: 0, length: ns.length),
        withTemplate: "$1"
    )
}

func linkified(_ text: String) -> AttributedString {
    // One pass over the text, rewriting both kinds of link as it goes and
    // remembering where each landed. Two passes cannot work: a range belongs
    // to the string it was measured in, so rewriting anything invalidates
    // every range found before it.
    var display = ""
    var links: [(Range<String.Index>, URL)] = []
    let ns = text as NSString
    var cursor = 0

    if let linkPattern {
        for match in linkPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            // Everything between the last match and this one, unchanged.
            display += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            cursor = match.range.location + match.range.length

            let whole = ns.substring(with: match.range)
            let markdownWords = match.range(at: 1)
            let markdownURL = match.range(at: 2)

            let label: String
            let target: URL?
            if markdownWords.location != NSNotFound, markdownURL.location != NSNotFound {
                // [words](url) — show the words.
                label = ns.substring(with: markdownWords)
                target = URL(string: ns.substring(with: markdownURL))
            } else {
                // A pasted address. Long ones become their host and an arrow;
                // short ones are already readable and stay as they are.
                let address = trimmingTrailingPunctuation(whole)
                // Whatever the trim gave back is punctuation, not address, so
                // it is put back into the text after the link.
                let tail = String(whole.dropFirst(address.count))
                target = URL(string: address)
                // Nov 16 — "should the link not have a little arrow?"
                //
                // Phoebe pasted https://amzn.eu/d/0hbGNZKT, which is 26
                // characters and so fell under the 48 this used to allow
                // through on the grounds that short addresses are "already
                // readable". That premise was the mistake: length is not
                // readability. A share code is opaque at any length, and
                // that one still wrapped onto two lines in a reply bubble.
                //
                // Every pasted address is its host and an arrow now. The full
                // address is not lost — it is what the link opens — and one
                // rule is easier to trust than a threshold nobody can see.
                let shown = "\(prettyHost(of: target) ?? "link") \u{2197}"
                let start = display.endIndex
                display += shown
                if let target { links.append((start..<display.endIndex, target)) }
                display += tail
                continue
            }

            let start = display.endIndex
            display += label
            if let target { links.append((start..<display.endIndex, target)) }
        }
    }
    display += ns.substring(from: cursor)

    var attributed = AttributedString(display)
    for (range, url) in links {
        guard let attrRange = Range(range, in: attributed) else { continue }
        attributed[attrRange].link = url
        // Oct 12 — "embed the links as hyperlinks that you can then click on."
        // They were already tappable; underlined body text doesn't read as a
        // link, so nobody knew to try. Colour is what makes it look like one
        // before you touch it.
        attributed[attrRange].foregroundColor = RexColor.primary
        attributed[attrRange].underlineStyle = .single
    }
    rexMarkMentions(in: &attributed, source: display)
    return attributed
}

/// Dec 27 — "should be able to tag a friend in the author section"
/// (Phoebe, build 114).
///
/// The tagging half already existed: AddRexView's note box has had a mention
/// picker for months, so typing "@gem" offers your friends and completes the
/// name. What was missing was the other half — notes were drawn with plain
/// Text, so the name you had just picked from a list rendered as ordinary
/// words. Kathryn's own card reads "Rex'd by Leo Bentley", typed by hand,
/// which is the feature being asked for and done manually.
///
/// Marked here, inside linkified, rather than by swapping each note over to
/// MentionedText: the feed card draws its quote twice, once invisibly, to
/// measure how tall it wants to be, and that trick needs a Text it can clamp
/// with lineLimit. Doing it here also means every caller of linkified gets
/// it at once — the card's quote, a list's note, and each bullet and
/// paragraph of a long one.
///
/// Appearance only. A link would make these tappable, and a tap with no
/// handler is given to the system, which tries to open rex-mention:// and
/// does nothing visible. MentionedText adds the link where a handler exists;
/// RexNotesText takes one now too.
///
/// The rule matches the database trigger's and MentionedText's — two to
/// thirty letters, digits or underscores — so what is marked here is
/// exactly what notified somebody.
func rexMarkMentions(in attributed: inout AttributedString, source: String) {
    var searchStart = source.startIndex
    while let at = source[searchStart...].firstIndex(of: "@") {
        var end = source.index(after: at)
        while end < source.endIndex,
              source[end].isLetter || source[end].isNumber || source[end] == "_" {
            end = source.index(after: end)
        }
        let name = source[source.index(after: at)..<end]
        if name.count >= 2, name.count <= 30, let range = Range(at..<end, in: attributed) {
            // Left alone if it is inside a link already: an email address
            // has an @ in it, and the address should keep looking like one.
            if attributed[range].link == nil {
                attributed[range].foregroundColor = RexColor.primary
                // Bolder than the words around it, whatever size they are.
                // A font here would override the caller's.
                attributed[range].inlinePresentationIntent = .stronglyEmphasized
            }
        }
        guard end < source.endIndex else { break }
        searchStart = end
    }
}

/// Nov 7 — "have we fixed the product linking so it becomes one neat arrow
/// when you upload a link in a comment or a blast or anywhere really?"
///
/// Gemma pasted two Amazon product links into a blast. Amazon's share URLs
/// carry ref, crid, dib, dib_tag, keywords, qid, sprefix and sr, so each was
/// about three hundred characters and rendered as fifteen lines of underlined
/// text. The two of them filled the screen and pushed the blast itself out of
/// sight.
///
/// That was fixed with a 48-character threshold, which held for nine days and
/// then met https://amzn.eu/d/0hbGNZKT — 26 characters, entirely opaque, and
/// still two wrapped lines in a reply. The threshold is gone: see linkified,
/// where every pasted address now collapses to its host.
///
/// The host, without the www., for the label on a shortened link.
private func prettyHost(of url: URL?) -> String? {
    guard let host = url?.host() else { return nil }
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
}

extension Text {
    /// `Text` over something somebody typed, with any addresses in it live.
    ///
    /// Oct 12 — a plain `Text(someNote)` was the default in most places user
    /// prose is shown, and card notes were the only ones running through
    /// linkified. This is short enough to be the easier thing to reach for.
    init(linked text: String) {
        self.init(linkified(text))
    }
}

/// The recognisable middle of an address — "Peckham", "Bristol" — rather than
/// the house number or the postcode.
///
/// Google formats as "165 Tyers St, London SE11 5HS, UK": the last component is
/// the country and the second-to-last carries the town and postcode, so we take
/// that and drop the postcode off the end.
func shortLocality(_ address: String?) -> String? {
    guard let address, !address.isEmpty else { return nil }
    let parts = address.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    guard parts.count >= 2 else { return parts.first }

    let candidate = parts[parts.count - 2]
    // Drop the postcode wherever it sits — after the town in the UK
    // ("London SE11 5HS"), before it in France ("29241 Locquirec"). A postcode
    // chunk contains a digit; a place name generally doesn't.
    let words = candidate.split(separator: " ").map(String.init)
    let cleaned = words.filter { !$0.contains(where: \.isNumber) }
    let city = cleaned.joined(separator: " ")
    let town = city.isEmpty ? candidate : city

    // Nov 28 — "for places in London, make the location pin more specific,
    // e.g. 'King's Cross, London'."
    //
    // London is one word for thirty miles of city, and on a card it tells you
    // almost nothing. Google's formatted address often carries the district
    // just before the town — "1 Bateman's Row, Shoreditch, London EC2A 3HH" —
    // and where it does, that is the half worth reading.
    //
    // Only where that chunk reads as a place rather than a street, because
    // "Stable St, London" is longer than "London" and says less. Where Google
    // gives no district at all this still returns the town on its own:
    // getting it every time means storing Google's own `neighborhood`
    // component at import, which is a column and an importer change rather
    // than a display one.
    if parts.count >= 3, let district = placeLikePart(parts[parts.count - 3]),
       district.caseInsensitiveCompare(town) != .orderedSame,
       district.count + town.count + 2 <= 30 {
        return "\(district), \(town)"
    }
    return town
}

/// Whether an address chunk names an area rather than a street.
///
/// A street line either has a number in it ("100 York Way") or ends in one of
/// the words streets end in. Everything else is treated as a district, which
/// is the right way round to be wrong: a missed district costs nothing, and a
/// street shown as one is actively misleading.
private func placeLikePart(_ raw: String) -> String? {
    let part = raw.trimmingCharacters(in: .whitespaces)
    guard !part.isEmpty, !part.contains(where: \.isNumber) else { return nil }
    let streetWords: Set<String> = [
        "st", "street", "rd", "road", "ave", "avenue", "ln", "lane",
        "dr", "drive", "way", "close", "cl", "court", "ct", "place", "pl",
        "sq", "square", "terrace", "yard", "mews", "gardens", "gdns",
        "crescent", "parade", "row", "walk", "wharf", "embankment",
        "rue", "boulevard", "bd", "impasse", "quai"
    ]
    let last = part.split(separator: " ").last.map {
        $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
    if let last, streetWords.contains(last) { return nil }
    // A French street line leads with its type rather than ending in it.
    let first = part.split(separator: " ").first?.lowercased()
    if let first, streetWords.contains(first) { return nil }
    return part
}

/// A button that only fires on a deliberate hold, not a tap — for actions
/// sitting inside a horizontal scroll row, where a quick tap is often really
/// a swipe that missed. Fills left-to-right over `holdDuration` as visual
/// feedback for how much longer to hold, and lets go cleanly if the finger
/// lifts or drags away early.
struct PressAndHoldButton: View {
    let label: String
    var holdDuration: Double = 0.6
    let action: () -> Void

    @State private var progress: Double = 0
    @State private var holdTask: Task<Void, Never>?

    var body: some View {
        Text(label)
            .font(RexFont.text(11, weight: .semibold))
            .foregroundStyle(RexColor.primaryForeground)
            .padding(.horizontal, RexSpacing.sm)
            .padding(.vertical, 4)
            .background(
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RexColor.primary.opacity(0.4)
                        RexColor.primary.frame(width: geo.size.width * progress)
                    }
                }
            )
            .clipShape(Capsule())
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in startHoldIfNeeded() }
                    .onEnded { _ in cancelHold() }
            )
    }

    private func startHoldIfNeeded() {
        guard holdTask == nil else { return }
        holdTask = Task {
            let steps = 30
            for i in 1...steps {
                try? await Task.sleep(nanoseconds: UInt64(holdDuration / Double(steps) * 1_000_000_000))
                if Task.isCancelled { return }
                await MainActor.run { progress = Double(i) / Double(steps) }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                let generator = UIImpactFeedbackGenerator(style: .medium)
                generator.impactOccurred()
                action()
                progress = 0
            }
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        withAnimation(.easeOut(duration: 0.2)) { progress = 0 }
    }
}

/// Downscales an image before it goes anywhere near the network. A 12MP
/// camera photo re-encoded at high quality but full resolution was routinely
/// several MB — vast overkill for a card thumbnail, and the reason feed
/// photos were slow to load. Caps the longest edge at 1600px, which still
/// looks sharp at any size we display, and re-encodes as JPEG so HEIC from
/// the camera roll uploads as something every client can decode.
func downscaledJPEG(_ data: Data, maxDimension: CGFloat = 1600, quality: CGFloat = 0.8) -> Data {
    guard let image = UIImage(data: data) else { return data }
    let longest = max(image.size.width, image.size.height)
    guard longest > maxDimension else {
        return image.jpegData(compressionQuality: quality) ?? data
    }
    let scale = maxDimension / longest
    let targetSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let renderer = UIGraphicsImageRenderer(size: targetSize)
    let resized = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: targetSize)) }
    return resized.jpegData(compressionQuality: quality) ?? data
}

/// Sept 2 — "keyboard should be able to be dropped down". Text inputs are
/// scattered across ~28 screens here, and only three of them (Login,
/// ItemDetail, BlastDetail) had any way to dismiss the keyboard at all —
/// everywhere else it came up and stayed up, covering whatever button you
/// were trying to reach next. Rather than hand-wire a focus binding per
/// screen, this pairs the two mechanisms people actually reach for:
/// swipe-down over a scroll view, and an explicit Done button above the
/// keyboard for the cases where there's nothing to scroll (a short sheet,
/// a single field) or where the swipe isn't discoverable.
extension View {
    func rexDismissableKeyboard() -> some View {
        self
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(
                            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
                        )
                    }
                    .font(RexFont.text(15, weight: .semibold))
                    .foregroundStyle(RexColor.primary)
                }
            }
    }
}

/// Sept 5 — "should colour code the map by sub-category (e.g. restaurant,
/// bar, cafe) not category (place vs event)". Pins were forest green for
/// everything except events, which told you almost nothing on a map where
/// nearly every pin is a place: what you actually want to see at a glance
/// is dinner vs drinks vs somewhere to stay.
///
/// Keyed off the sub-categories in `rexSubcategories[.place]`, plus event.
/// Hues are spread widely rather than tastefully close together — these are
/// 20pt map pins, so they have to be told apart at a glance, not admired.
func rexSubcategoryColor(genre: String?, type: String?) -> Color {
    if RexCategory(rawType: type) == .event { return Color(hex: "C43F82") }
    // A place can carry several sub-categories ("Restaurant, Bar"); the
    // first is what the pin goes by, so a wine bar filed under both reads
    // as whichever the user themselves listed first.
    switch splitGenres(genre).first?.lowercased() {
    case "restaurant":       return Color(hex: "C0473E")   // red
    case "private dining":   return Color(hex: "8457C9")   // plum
    case "bar":              return Color(hex: "C98A2E")   // amber
    case "pub":              return Color(hex: "7A4A1E")   // dark ale
    case "café", "cafe":     return Color(hex: "8A6D3B")   // brown
    case "beauty":           return Color(hex: "D2699A")   // pink
    case "accommodation":    return Color(hex: "3E7CB1")   // blue
    case "shop":             return Color(hex: "1F9A8D")   // teal
    case "activity":         return Color(hex: "5B8C3A")   // green
    case "town":             return Color(hex: "6B7A8F")   // slate
    case "for kids":         return Color(hex: "5B5FC7")   // indigo
    default:                 return Color(hex: "173626")   // forest, as before
    }
}

/// Oct 1 — "change pins to have icons and colours that match the colours in
/// the menu". The colour above and this symbol are the same key seen twice:
/// the filter chips carry both, so a pin reads as its category whether you
/// are matching it to a chip or just glancing at the map.
func rexSubcategorySymbol(genre: String?, type: String?) -> String {
    if RexCategory(rawType: type) == .event { return "ticket.fill" }
    switch splitGenres(genre).first?.lowercased() {
    case "restaurant":       return "fork.knife"
    case "private dining":   return "fork.knife.circle.fill"
    case "bar":              return "wineglass.fill"
    case "pub":              return "mug.fill"
    case "café", "cafe":     return "cup.and.saucer.fill"
    // Dec 6 — the chip row shows these icons now as well as the pins ("and
    // repeat the icons here"), which made it obvious that four of the
    // thirteen sub-categories had never had one and were falling through to a
    // generic mappin: on the map as well as in the key. "Beauty" was the
    // sharpest of them — the case was written against a name that does not
    // exist, since the chip has always read "Beauty & spa", so it has matched
    // nothing since the day it was added.
    case "beauty", "beauty & spa": return "sparkles"
    case "bakery":           return "birthday.cake.fill"
    case "museum & gallery": return "building.columns.fill"
    case "outdoors":         return "leaf.fill"
    case "accommodation":    return "bed.double.fill"
    case "shop":             return "bag.fill"
    case "activity":         return "figure.walk"
    case "town":             return "building.2.fill"
    case "for kids":         return "figure.and.child.holdinghands"
    // "Other" lands here and should: it is the one that genuinely has no
    // shape of its own.
    default:                 return "mappin"
    }
}

/// The sub-categories the map offers as filters, in the order the legend
/// and chip row show them.
let rexMapSubcategories: [String] = (rexSubcategories[.place] ?? []) + ["Event"]


/// Sept 15 — "maybe ranked in order of how often that person adds them"
/// (Danny). Each category's sub-categories, with the ones you pick most
/// often moved to the front. Counted on this phone as you post — it's a
/// convenience, not something worth a server round trip or a column.
/// "Other" always stays last; ties keep the default order above.
enum RexSubcategoryUsage {
    private static func key(_ category: RexCategory) -> String { "rex.subcategoryUse.\(category.rawValue)" }

    static func record(_ category: RexCategory, _ picked: [String]) {
        guard !picked.isEmpty else { return }
        var counts = UserDefaults.standard.dictionary(forKey: key(category)) as? [String: Int] ?? [:]
        for name in picked { counts[name, default: 0] += 1 }
        UserDefaults.standard.set(counts, forKey: key(category))
    }

    static func counts(_ category: RexCategory) -> [String: Int] {
        UserDefaults.standard.dictionary(forKey: key(category)) as? [String: Int] ?? [:]
    }
}

func rexOrderedSubcategories(_ category: RexCategory) -> [String] {
    let defaults = rexSubcategories[category] ?? []
    let counts = RexSubcategoryUsage.counts(category)
    guard !counts.isEmpty else { return defaults }
    let position = Dictionary(uniqueKeysWithValues: defaults.enumerated().map { ($1, $0) })
    return defaults.sorted { a, b in
        if a == "Other" { return false }
        if b == "Other" { return true }
        let ca = counts[a] ?? 0, cb = counts[b] ?? 0
        if ca != cb { return ca > cb }
        return (position[a] ?? 0) < (position[b] ?? 0)
    }
}
