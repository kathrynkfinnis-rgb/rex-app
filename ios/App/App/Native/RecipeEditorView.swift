import SwiftUI
import PhotosUI

/// Recipe text parsing, mirroring src/lib/recipe.ts so a recipe written on
/// the phone and one written on the web round-trip identically.
enum RexRecipe {
    private static let stepVerbs: Set<String> = [
        "preheat", "heat", "mix", "add", "combine", "stir", "whisk", "pour",
        "bake", "cook", "simmer", "boil", "fry", "roast", "chop", "slice",
        "dice", "mince", "season", "serve", "let", "cover", "remove", "place",
        "transfer", "reduce", "drain", "rest", "cool", "garnish", "repeat",
        "set", "line", "grease", "sprinkle", "spread", "layer", "roll",
        "knead", "whip", "beat", "melt", "toss", "fold", "arrange", "top",
        "drizzle", "spoon", "divide", "return", "bring", "turn", "flip", "rub",
        "marinate", "chill", "freeze", "warm", "blend", "process", "strain",
        "peel", "trim", "crush", "squeeze", "zest", "coat", "dust", "brush",
        "put", "leave", "meanwhile",
    ]

    static func isIngredientsHeading(_ line: String) -> Bool {
        let l = line.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: " #:*-"))
        return l == "ingredient" || l == "ingredients"
    }

    static func isMethodHeading(_ line: String) -> Bool {
        let l = line.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: " #:*-"))
        return ["method", "instruction", "instructions", "step", "steps",
                "direction", "directions", "preparation", "how to make",
                "how to cook", "what to do"].contains(l)
    }

    /// Reads like an instruction: numbered, long, or opening with a cooking verb.
    static func looksLikeStep(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.range(of: "^\\d+[.)]\\s+", options: .regularExpression) != nil { return true }
        if t.count > 80 { return true }
        let first = t.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .first(where: { !$0.isEmpty }) ?? ""
        return stepVerbs.contains(first)
    }

    static func stripBullet(_ line: String) -> String {
        line.replacingOccurrences(
            of: "^\\s*(?:[-*•·]|\\d+[.)])\\s+", with: "", options: .regularExpression
        ).trimmingCharacters(in: .whitespaces)
    }

    /// Splits free text into ingredients and method, coping with documents
    /// that have no headings at all.
    static func parse(_ text: String) -> (ingredients: [String], method: [String]) {
        let src = text.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !src.isEmpty else { return ([], []) }

        var section: String? = nil
        var ingredients: [String] = []
        var method: [String] = []

        for raw in src.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if isIngredientsHeading(line) { section = "ing"; continue }
            if isMethodHeading(line) { section = "method"; continue }

            if section != "method" && looksLikeStep(line) { section = "method" }
            if section == nil { section = "ing" }

            let clean = stripBullet(line)
            if clean.isEmpty { continue }
            if section == "ing" { ingredients.append(clean) } else { method.append(clean) }
        }
        return (ingredients, method)
    }

    static func serialize(ingredients: [String], method: [String]) -> String {
        let ing = ingredients.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let met = method.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var parts: [String] = []
        if !ing.isEmpty {
            parts.append("## Ingredients")
            parts.append(contentsOf: ing.map { "- \($0)" })
        }
        if !met.isEmpty {
            if !parts.isEmpty { parts.append("") }
            parts.append("## Method")
            parts.append(contentsOf: met.enumerated().map { "\($0.offset + 1). \($0.element)" })
        }
        return parts.joined(separator: "\n")
    }
}

/// Paste a whole recipe and have it split into ingredients and method, or
/// build it line by line. Restores the web behaviour testers missed.
struct RecipeEditorView: View {
    @Binding var recipeText: String
    /// #21 — filled in from a transcribed photo's title, if the source
    /// field is still empty when one comes back. Optional so existing call
    /// sites that don't care about this keep compiling unchanged.
    var title: Binding<String>? = nil

    @State private var ingredients: [String] = [""]
    @State private var method: [String] = [""]
    @State private var showPaste = false
    @State private var pasteBuffer = ""
    @State private var loaded = false

    /// A cookbook spread is two pages; the edge function caps at the same
    /// number and answers 400 above it.
    static let maxRecipePages = 2

    /// Dec 27 — a list, up to two: a recipe on a cookbook spread is two
    /// pages. Camera capture stays one shot at a time; the library is where
    /// "upload two photos" was asked for, and a two-shot camera flow is a
    /// different piece of work.
    @State private var photoSelection: [PhotosPickerItem] = []
    /// Oct 13 — "go direct to camera rather than having to take photo first."
    @State private var showCamera = false
    @State private var isImportingPhoto = false
    @State private var importError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: RexSpacing.lg) {
            HStack {
                Text("Recipe")
                    .font(RexFont.text(14, weight: .semibold))
                    .foregroundStyle(RexColor.foreground)
                Spacer()
                // #21 — a photo of a cookbook page, handwritten card, or
                // screenshot, transcribed and split the same way pasted
                // text is. PhotosPickerItem rather than a plain Button so
                // this is one tap straight into the library, no
                // intermediate sheet.
                // Oct 13 — "when adding a recipe and import from photo, can
                // you go direct to camera rather than having to take photo
                // first." One tap into the camera, not a menu asking which
                // kind of photo you meant: a cookbook open in front of you is
                // the case this button exists for.
                //
                // The library keeps its own button rather than being folded
                // into a menu, because a screenshot of a recipe site is just
                // as common as a page you are holding, and neither should
                // cost an extra tap. On a device with no camera — the
                // Simulator, or one restricted by Screen Time — only the
                // library button appears.
                if RexCameraPicker.isAvailable {
                    Button {
                        showCamera = true
                    } label: {
                        HStack(spacing: 4) {
                            if isImportingPhoto {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "camera.fill").font(.system(size: 11))
                            }
                            Text("Scan a recipe").font(RexFont.text(12, weight: .medium))
                        }
                        .foregroundStyle(RexColor.primaryForeground)
                        .padding(.horizontal, RexSpacing.md)
                        .padding(.vertical, 6)
                        .background(RexColor.primary)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isImportingPhoto)
                }

                PhotosPicker(selection: $photoSelection,
                             maxSelectionCount: RecipeEditorView.maxRecipePages,
                             matching: .images) {
                    HStack(spacing: 4) {
                        Image(systemName: "photo.on.rectangle").font(.system(size: 11))
                        Text(RexCameraPicker.isAvailable ? "Library" : "Import from photo")
                            .font(RexFont.text(12, weight: .medium))
                    }
                    .foregroundStyle(RexColor.primary)
                    .padding(.horizontal, RexSpacing.md)
                    .padding(.vertical, 6)
                    .background(RexColor.badgeBackground)
                    .clipShape(Capsule())
                }
                .disabled(isImportingPhoto)

                Button {
                    showPaste.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.clipboard").font(.system(size: 11))
                        Text("Paste whole recipe").font(RexFont.text(12, weight: .medium))
                    }
                    .foregroundStyle(RexColor.primary)
                    .padding(.horizontal, RexSpacing.md)
                    .padding(.vertical, 6)
                    .background(RexColor.badgeBackground)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            // Sept 15 — "if recipe photos go to Claude for import, be able
            // to tell a user what happens to that photo afterwards". Said
            // here, where the choice is made, not only in the policy.
            Text("Import from photo sends the photo to our AI provider (Anthropic) just to read the recipe. Rex doesn\u{2019}t save the photo \u{2014} only the recipe text you choose to post.")
                .font(RexFont.text(11))
                .foregroundStyle(RexColor.mutedForeground)
                .fixedSize(horizontal: false, vertical: true)

            if let importError {
                Text(importError)
                    .font(RexFont.text(12))
                    .foregroundStyle(RexColor.destructive)
            }

            if showPaste {
                VStack(alignment: .leading, spacing: RexSpacing.sm) {
                    Text("Paste from anywhere — we'll split the ingredients and steps.")
                        .font(RexFont.text(12))
                        .foregroundStyle(RexColor.mutedForeground)
                    TextEditor(text: $pasteBuffer)
                        .font(RexFont.text(13))
                        .frame(height: 150)
                        .padding(RexSpacing.sm)
                        .background(RexColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                                .stroke(RexColor.border, lineWidth: 1)
                        )
                    HStack {
                        Button("Cancel") { showPaste = false; pasteBuffer = "" }
                            .font(RexFont.text(13))
                            .foregroundStyle(RexColor.mutedForeground)
                        Spacer()
                        Button("Split it up") { applyPaste() }
                            .font(RexFont.text(13, weight: .semibold))
                            .foregroundStyle(RexColor.primary)
                    }
                }
                .padding(RexSpacing.md)
                .background(RexColor.muted)
                .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
            }

            section(title: "Ingredients", items: $ingredients, placeholder: "e.g. 200g plain flour")
            section(title: "Method", items: $method, placeholder: "Describe the step…")
        }
        .onAppear {
            guard !loaded else { return }
            let parsed = RexRecipe.parse(recipeText)
            if !parsed.ingredients.isEmpty { ingredients = parsed.ingredients }
            if !parsed.method.isEmpty { method = parsed.method }
            loaded = true
        }
        .onChange(of: ingredients) { _, _ in push() }
        .onChange(of: method) { _, _ in push() }
        .onChange(of: photoSelection) { _, items in
            guard !items.isEmpty else { return }
            Task { await importFromPhotos(items) }
        }
        .fullScreenCover(isPresented: $showCamera) {
            // The crop box, kept for this caller: a cookbook page is what it
            // is for. See the note on allowsEditing.
            RexCameraPicker(allowsEditing: true) { image in
                Task { await importFromCapture(image) }
            }
            .ignoresSafeArea()
        }
    }

    private func section(title: String, items: Binding<[String]>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: RexSpacing.sm) {
            HStack {
                Text(title)
                    .font(RexFont.display(18, weight: .semibold))
                    .foregroundStyle(RexColor.foreground)
                Spacer()
                Text("\(items.wrappedValue.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count)")
                    .font(RexFont.text(12))
                    .foregroundStyle(RexColor.mutedForeground)
            }

            // #123 — order matters here more than almost anywhere else in
            // the app (Method is literally numbered 1, 2, 3…), and there was
            // previously no way to fix it short of deleting and retyping
            // every line back in the right order. Up/down rather than true
            // finger-drag, same pragmatic call as trip stops (#122) — this
            // is a plain VStack/ForEach, not a List, and reordering by
            // dragging a row while its TextField still wants tap-to-focus
            // underneath it is a lot more gesture-conflict risk for the
            // same net result.
            ForEach(items.wrappedValue.indices, id: \.self) { i in
                HStack(spacing: RexSpacing.sm) {
                    VStack(spacing: 2) {
                        Button {
                            guard i > 0 else { return }
                            items.wrappedValue.swapAt(i, i - 1)
                        } label: {
                            Image(systemName: "chevron.up").font(.system(size: 10, weight: .semibold))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .disabled(i == 0)
                        Button {
                            guard i < items.wrappedValue.count - 1 else { return }
                            items.wrappedValue.swapAt(i, i + 1)
                        } label: {
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .disabled(i == items.wrappedValue.count - 1)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(RexColor.mutedForeground)

                    // #173 — a plain single-line TextField truncates a long
                    // ingredient/method step with "…" and there's no way to
                    // read or fix the hidden part short of arrow-keying
                    // through it blind. axis: .vertical makes the field grow
                    // with its content instead, same pattern as every other
                    // free-text field in the app (note, trip note, etc.).
                    TextField(placeholder, text: Binding(
                        get: { i < items.wrappedValue.count ? items.wrappedValue[i] : "" },
                        set: { if i < items.wrappedValue.count { items.wrappedValue[i] = $0 } }
                    ), axis: .vertical)
                    .font(RexFont.text(15))
                    .lineLimit(1...6)
                    .padding(RexSpacing.md)
                    .background(RexColor.card)
                    .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                            .stroke(RexColor.border, lineWidth: 1)
                    )

                    if items.wrappedValue.count > 1 {
                        Button {
                            items.wrappedValue.remove(at: i)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11))
                                .foregroundStyle(RexColor.mutedForeground)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                items.wrappedValue.append("")
            } label: {
                HStack(spacing: 4) {
                    // Nov 27 — "recipe now way too spaced out. Revert to old
                    // spacing" (Phoebe).
                    //
                    // This "+" carried `.frame(minHeight: 44)`: a tap target
                    // drawn on an 11-point glyph sitting inside a button that
                    // was already the target. It bought nothing and made every
                    // Add row 44 points tall in a column of 20-point ones,
                    // which is most of what "too spaced out" was. The same
                    // mistake was in seven rows across the app and they all
                    // came out together.
                    Image(systemName: "plus").font(.system(size: 11))
                    Text("Add").font(RexFont.text(13))
                }
                .foregroundStyle(RexColor.mutedForeground)
            }
            .buttonStyle(.plain)
        }
    }

    private func applyPaste() {
        guard !pasteBuffer.trimmingCharacters(in: .whitespaces).isEmpty else {
            showPaste = false
            return
        }
        let parsed = RexRecipe.parse(pasteBuffer)
        if parsed.ingredients.isEmpty && parsed.method.isEmpty {
            // Nothing recognisable — keep it as a single step rather than lose it.
            method = [pasteBuffer.trimmingCharacters(in: .whitespaces)]
        } else {
            if !parsed.ingredients.isEmpty { ingredients = parsed.ingredients }
            if !parsed.method.isEmpty { method = parsed.method }
        }
        pasteBuffer = ""
        showPaste = false
        push()
    }

    private func push() {
        recipeText = RexRecipe.serialize(ingredients: ingredients, method: method)
    }

    /// A photo straight from the camera. Joins the library path as soon as
    /// there are bytes — everything after that is the same work.
    private func importFromCapture(_ image: UIImage) async {
        guard let data = image.jpegData(compressionQuality: 0.9) else {
            importError = "Couldn't read that photo. Try again, or paste the recipe as text."
            return
        }
        await transcribe([downscaledJPEG(data)])
    }

    /// One or two pages of the same recipe, in the order they were picked.
    ///
    /// A page that will not load is skipped rather than failing the import:
    /// one page of a spread is still most of a recipe, and the alternative
    /// is an error where the user can see a perfectly good photograph.
    private func importFromPhotos(_ items: [PhotosPickerItem]) async {
        defer { photoSelection = [] }
        var pages: [Data] = []
        for item in items.prefix(RecipeEditorView.maxRecipePages) {
            if let data = try? await item.loadTransferable(type: Data.self) {
                pages.append(downscaledJPEG(data))
            }
        }
        guard !pages.isEmpty else {
            importError = "Couldn't read those photos. Try again, or paste the recipe as text."
            return
        }
        await transcribe(pages)
    }

    private func transcribe(_ jpegs: [Data]) async {
        isImportingPhoto = true
        importError = nil
        defer { isImportingPhoto = false }
        do {
            let (extractedTitle, text) = try await RexAPI.shared.extractRecipeFromPhotos(jpegs)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                importError = "Couldn't find a recipe in that photo — try a clearer shot, or paste it as text instead."
                return
            }
            let parsed = RexRecipe.parse(text)
            if parsed.ingredients.isEmpty && parsed.method.isEmpty {
                // Same fallback as applyPaste(): unrecognisable shape, but
                // don't lose what was transcribed.
                method = [text.trimmingCharacters(in: .whitespaces)]
            } else {
                if !parsed.ingredients.isEmpty { ingredients = parsed.ingredients }
                if !parsed.method.isEmpty { method = parsed.method }
            }
            if let extractedTitle, !extractedTitle.isEmpty,
               let title, title.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty {
                title.wrappedValue = extractedTitle
            }
            push()
        } catch {
            importError = error.localizedDescription
        }
    }
}
