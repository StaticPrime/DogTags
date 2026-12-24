import DogTagsKit
import SwiftUI

/// The files and whose they are, the files that are nobody's, and the people with no picture, before any go into the badge.
struct MatchPhotosSheet: View {
    @Bindable var model: MatchPhotosModel
    /// How tall the lists are.
    var listHeight = 230.0
    let add: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Match Photos").font(.headline).accessibilityAddTraits(.isHeader)
                Text("Photos are matched by their files’ names: a person’s name or ID number. Check them before they’re added.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Picker("Show", selection: $model.list) {
                Text("Matched (\(model.matched.count))").tag(MatchPhotosModel.List.matched)
                Text("Other Files (\(model.unmatchedFiles.count))").tag(MatchPhotosModel.List.files)
                Text("People Without a Photo (\(model.peopleWithout.count))").tag(MatchPhotosModel.List.people)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            list
                .frame(height: listHeight)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color(nsColor: .separatorColor)))
            options
            Divider()
            bottom
        }
        .padding(20)
        .frame(width: 600)
    }

    // MARK: Lists

    @ViewBuilder private var list: some View {
        switch model.list {
        case .matched:
            rows(model.matched, empty: "No file’s name matches anybody.") { file in
                MatchedFileRow(file: file, model: model)
            }
        case .files:
            rows(model.unmatchedFiles, empty: "Every file has its person.") { file in
                MatchedFileRow(file: file, model: model)
            }
        case .people:
            rows(model.peopleWithout, empty: "Everyone has a photo.") { record in
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.square").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(model.title(of: record.id)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 22)
            }
        }
    }

    private func rows<Item: Identifiable, Row: View>(_ items: [Item], empty: String, @ViewBuilder row: @escaping (Item) -> Row) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(items) { item in
                    VStack(spacing: 0) {
                        row(item).padding(.horizontal, 10).padding(.vertical, 5)
                        Divider().padding(.leading, 10)
                    }
                }
            }
        }
        .overlay { if items.isEmpty { Text(empty).foregroundStyle(.secondary) } }
        .disabled(model.isWorking)
    }

    // MARK: Options

    private var options: some View {
        HStack(spacing: 18) {
            Picker("Field:", selection: $model.destination) {
                ForEach(model.choices, id: \.destination) { Text($0.title).tag($0.destination) }
            }
            .fixedSize()
            .help("The field of each record that keeps the photo")
            if model.alreadyThere > 0 {
                Toggle(model.alreadyThere == 1 ? "Replace the photo 1 person has already" : "Replace the photos \(model.alreadyThere.formatted()) people have already",
                       isOn: $model.replaces)
            }
        }
        .disabled(model.isWorking)
    }

    @ViewBuilder private var bottom: some View {
        let count = model.toAdd.count
        HStack(spacing: 12) {
            if model.isWorking {
                MatchProgress(model: model)
            } else {
                Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
            Button(count == 1 ? "Add 1 Photo" : "Add \(count.formatted()) Photos", action: add)
                .keyboardShortcut(.defaultAction)
                .disabled(count == 0 || model.isWorking)
        }
    }

    /// Files passed over, if any were.
    private var note: String {
        var notes: [String] = []
        if model.found.others > 0 { notes.append("\(ImportSummary.count(model.found.others, "other file")) in the folder \(model.found.others == 1 ? "isn’t a picture" : "aren’t pictures").") }
        if model.found.isCut { notes.append("Only the first \(PictureFiles.limit.formatted()) files were looked at.") }
        return notes.joined(separator: " ")
    }
}

/// How far adding has come. On its own, so the lists aren't drawn again for each photo.
private struct MatchProgress: View {
    let model: MatchPhotosModel

    var body: some View {
        let done = model.progress ?? 0, count = model.toAdd.count
        ProgressView(value: Double(min(done, count)), total: Double(max(count, 1))) {
            Text("Getting photo \(min(done + 1, max(count, 1)).formatted()) of \(count.formatted())").font(.callout).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }
}

/// A file, whose it is, and the buttons to change that.
private struct MatchedFileRow: View {
    let file: MatchPhotosModel.File
    let model: MatchPhotosModel

    var body: some View {
        let owner = model.owners[file.id]
        HStack(spacing: 10) {
            FileThumbnail(url: file.url)
            Text(file.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading).help(file.name)
            if let owner {
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.title(of: owner)).lineLimit(1).truncationMode(.tail)
                    if model.hasPicture(owner) {
                        Text(model.replaces ? "Replaces their photo" : "Has a photo already").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if let spare = model.spares[file.id] {
                Text("Another file is used for \(model.title(of: spare))").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(owner == nil ? "Choose Person…" : "Change…") { model.choosing = file.id }
                .accessibilityLabel(owner == nil ? "Choose Person for \(file.name)" : "Change Person for \(file.name)")
                .popover(isPresented: Binding(get: { model.choosing == file.id }, set: { if !$0, model.choosing == file.id { model.choosing = nil } }), arrowEdge: .trailing) {
                    RecordChooser(model: model.people) { record in
                        model.give(file.id, to: record)
                        model.choosing = nil
                    }
                }
            if owner != nil {
                Button { model.drop(file.id) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.borderless)
                    .help("Don’t use this file")
                    .accessibilityLabel("Don’t Use \(file.name)")
            }
        }
        .controlSize(.small)
        .font(.body)
    }
}

/// A small picture of a file, read as its row comes into view.
private struct FileThumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "photo").foregroundStyle(.tertiary)
            }
        }
        .frame(width: 28, height: 28)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .accessibilityHidden(true)
        .task(id: url) {
            let url = url
            image = try? await PictureWork.run { try RecordPhotoImport.decode(Data(contentsOf: url, options: .mappedIfSafe), longEdge: 84) }
        }
    }
}

/// A list of people to pick one from, with a field to find them by anything in their records.
struct RecordChooser: View {
    let model: RecordChooserModel
    let choose: (RecordID) -> Void
    @State private var typed = ""
    @State private var selection: RecordID?
    @FocusState private var isTyping: Bool

    var body: some View {
        let (people, hasMore) = model.find(typed)
        VStack(alignment: .leading, spacing: 8) {
            TextField("Find a Person", text: $typed, prompt: Text("Name, number or anything else"))
                .textFieldStyle(.roundedBorder)
                .focused($isTyping)
                // Return takes the person picked, or the only one found.
                .onSubmit { if let id = selection ?? (people.count == 1 ? people[0].id : nil) { choose(id) } }
            List(people, selection: $selection) { person in
                Text(person.title).lineLimit(1)
            }
            .listStyle(.plain)
            .contextMenu(forSelectionType: RecordID.self) { _ in } primaryAction: { ids in if let id = ids.first { choose(id) } }
            .overlay { if people.isEmpty { Text("No Results").foregroundStyle(.secondary) } }
            HStack {
                if hasMore { Text("Type to find others.").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("Choose") { if let selection { choose(selection) } }.disabled(selection == nil)
            }
        }
        .padding(12)
        .frame(width: 280, height: 300)
        .onAppear { isTyping = true }
    }
}
