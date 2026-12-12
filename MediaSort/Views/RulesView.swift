import SwiftUI

struct RulesView: View {
    @EnvironmentObject var organizer: MediaOrganizer
    @State private var keyword = ""
    @State private var labelName = ""
    @State private var colorHex = SourceLabel.palette[5]
    @State private var field: RuleField = .filename

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Auto-sort new saves", isOn: $organizer.autoSort)
                    Toggle("Prefix album names", isOn: $organizer.useAlbumPrefix)
                    Toggle("Deep metadata scan", isOn: $organizer.deepScan)
                } header: {
                    Text("Sorting")
                } footer: {
                    Text("Auto-sort files new photos/videos live while MediaSort is open and periodically in the background. Album names look like “\(organizer.useAlbumPrefix ? AlbumManager.prefix : "")WhatsApp”. Deep scan reads EXIF/QuickTime metadata when a filename isn't enough (slower).")
                }

                Section {
                    if organizer.rules.isEmpty {
                        Text("No custom rules yet.").foregroundStyle(.secondary)
                    }
                    ForEach(organizer.rules) { rule in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("“\(rule.keyword)”").font(.body.monospaced())
                                Text(rule.field.title).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            LabelPill(label: rule.label, compact: true)
                            Toggle("", isOn: Binding(get: { rule.enabled }, set: { organizer.setRule(rule.id, enabled: $0) }))
                                .labelsHidden()
                        }
                    }
                    .onDelete { organizer.deleteRules(at: $0) }
                } header: {
                    Text("Custom rules")
                } footer: {
                    Text("Rules run first. Example: filename contains “snaptik” → TikTok, or “Babe” → a custom album.")
                }

                Section("Add rule") {
                    TextField("Keyword (e.g. snaptik, IMG-2026, receipt)", text: $keyword)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("Match in", selection: $field) {
                        ForEach(RuleField.allCases) { Text($0.title).tag($0) }
                    }
                    TextField("Album / label (WhatsApp, TikTok, or any new name)", text: $labelName)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(SourceLabel.builtins.filter { $0.key != "other" }) { l in
                                Button { labelName = l.name } label: { LabelPill(label: l, compact: true) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    ColorRow(selected: $colorHex)
                    Button("Add Rule") {
                        organizer.addRule(keyword: keyword.trimmingCharacters(in: .whitespaces),
                                          labelName: labelName.trimmingCharacters(in: .whitespaces),
                                          colorHex: colorHex, field: field)
                        keyword = ""; labelName = ""
                    }
                    .disabled(keyword.trimmingCharacters(in: .whitespaces).isEmpty || labelName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle("Rules")
        }
    }
}
