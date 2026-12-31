import SwiftUI

struct HistoryView: View {
    @ObservedObject var viewModel: TranslationViewModel
    let theme: TideTheme
    @State private var searchText = ""
    @State private var showClearConfirm = false
    @State private var showResetConfirm = false

    private var filteredItems: [TranslationHistoryItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return viewModel.historyItems }
        return viewModel.historyItems.filter {
            $0.sourceText.lowercased().contains(query) ||
                $0.translatedText.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(L10n.t("history.title"))
                    .font(theme.font(size: 13, weight: .semibold))
                    .foregroundColor(theme.appText)
                Spacer()
                if !viewModel.historyItems.isEmpty {
                    Button {
                        showClearConfirm = true
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5))
                            .foregroundColor(theme.appMuted)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("history.clear"))
                    .pointerCursor()
                }
                Button {
                    viewModel.isHistoryVisible = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(theme.appMuted)
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(theme.appMuted)
                TextField(L10n.t("history.searchPlaceholder"), text: $searchText)
                    .textFieldStyle(.plain)
                    .font(theme.font(size: 12))
                    .foregroundColor(theme.appText)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(theme.appMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(theme.appControl)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(theme.appBorder, lineWidth: 1)
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            Rectangle().fill(theme.appBorder).frame(height: 1)

            if viewModel.isHistoryCorrupted {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 20))
                        .foregroundColor(theme.danger)
                    Text(L10n.t("history.corrupted"))
                        .font(theme.font(size: 12))
                        .foregroundColor(theme.appMuted)
                        .multilineTextAlignment(.center)
                    StyledButton(
                        title: L10n.t("history.resetFile"),
                        variant: .danger,
                        theme: theme,
                        height: 28
                    ) {
                        showResetConfirm = true
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredItems.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.system(size: 20))
                        .foregroundColor(theme.appMuted.opacity(0.6))
                    Text(searchText.isEmpty ? L10n.t("history.empty") : L10n.t("history.noMatches"))
                        .font(theme.font(size: 12))
                        .foregroundColor(theme.appMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filteredItems) { item in
                            HistoryRowView(
                                item: item,
                                isModelAvailable: viewModel.isModelAvailable(item.modelRef),
                                theme: theme,
                                onSelect: { viewModel.restoreHistoryItem(item) },
                                onDelete: { viewModel.deleteHistoryItem(item) }
                            )
                        }
                    }
                    .padding(8)
                }
            }
        }
        .background(theme.appSidebar)
        .alert(L10n.t("history.clearTitle"), isPresented: $showClearConfirm) {
            Button(L10n.t("common.cancel"), role: .cancel) {}
            Button(L10n.t("history.clear"), role: .destructive) {
                viewModel.clearHistory()
            }
        } message: {
            Text(L10n.t("history.clearMessage"))
        }
        .alert(L10n.t("history.resetTitle"), isPresented: $showResetConfirm) {
            Button(L10n.t("common.cancel"), role: .cancel) {}
            Button(L10n.t("history.resetFile"), role: .destructive) {
                viewModel.clearHistory()
            }
        } message: {
            Text(L10n.t("history.resetMessage"))
        }
    }
}

private struct HistoryRowView: View {
    let item: TranslationHistoryItem
    let isModelAvailable: Bool
    let theme: TideTheme
    let onSelect: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.sourceText.replacingOccurrences(of: "\n", with: " "))
                        .font(theme.font(size: 12.5, weight: .medium))
                        .foregroundColor(theme.appText)
                        .lineLimit(1)
                    Spacer()
                    if isHovered {
                        Button(action: onDelete) {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5))
                                .foregroundColor(theme.appMuted)
                        }
                        .buttonStyle(.plain)
                        .pointerCursor()
                    }
                }
                Text(item.translatedText.replacingOccurrences(of: "\n", with: " "))
                    .font(theme.font(size: 11.5))
                    .foregroundColor(theme.appMuted)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text("\(TranslationLanguage.localizedDisplayName(for: item.detectedLanguage ?? item.sourceLanguage)) → \(TranslationLanguage.localizedDisplayName(for: item.targetLanguage))")
                        .lineLimit(1)
                    Text("·")
                    Text(item.modelName)
                        .lineLimit(1)
                    if !isModelAvailable {
                        Image(systemName: "exclamationmark.circle")
                            .font(.system(size: 9.5))
                            .foregroundColor(theme.danger)
                            .help(L10n.t("history.modelUnavailable"))
                    }
                    Spacer()
                }
                .font(theme.font(size: 10))
                .foregroundColor(theme.appMuted.opacity(0.8))

                HStack {
                    Text(Self.timeFormatter.string(from: item.createdAt))
                    if let usage = item.usage, !usage.formattedSummary.isEmpty {
                        Text("·")
                        Text(usage.formattedSummary)
                            .monospacedDigit()
                            .help(usage.formattedDetail)
                    }
                    Spacer()
                }
                .font(theme.font(size: 9.5))
                .foregroundColor(theme.appMuted.opacity(0.65))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? theme.appControl : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .pointerCursor()
    }
}
