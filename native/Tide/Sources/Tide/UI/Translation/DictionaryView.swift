import SwiftUI

struct DictionaryView: View {
    let state: DictionaryUIState
    let theme: TideTheme
    let onRetry: () -> Void

    var body: some View {
        switch state {
        case .idle:
            EmptyView()
        case .available:
            Button(action: onRetry) {
                HStack(spacing: 6) {
                    Image(systemName: "book")
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.accent)
                    Text(L10n.t("dictionary.lookupAction"))
                        .font(theme.font(size: 12, weight: .medium))
                        .foregroundColor(theme.accent)
                    Spacer()
                    Text(L10n.t("dictionary.aiBadge"))
                        .font(theme.font(size: 10))
                        .foregroundColor(theme.appMuted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(cardBackground)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerCursor()
        case .loading:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(L10n.t("dictionary.loading"))
                    .font(theme.font(size: 12))
                    .foregroundColor(theme.appMuted)
                Spacer()
            }
            .padding(12)
            .background(cardBackground)

        case .failed:
            HStack(spacing: 10) {
                Image(systemName: "book.closed")
                    .font(.system(size: 12))
                    .foregroundColor(theme.appMuted)
                Text(L10n.t("dictionary.unavailable"))
                    .font(theme.font(size: 12))
                    .foregroundColor(theme.appMuted)
                Spacer()
                Button(L10n.t("common.retry"), action: onRetry)
                    .buttonStyle(.plain)
                    .font(theme.font(size: 12, weight: .medium))
                    .foregroundColor(theme.accent)
                    .pointerCursor()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(cardBackground)

        case .loaded(let entry):
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(entry.word)
                        .font(theme.font(size: 14, weight: .semibold))
                        .foregroundColor(theme.appText)
                        .textSelection(.enabled)
                    if let ipa = entry.ipa, !ipa.isEmpty {
                        Text(ipa)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(theme.appMuted)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Text(L10n.t("dictionary.aiBadge"))
                        .font(theme.font(size: 10, weight: .medium))
                        .foregroundColor(theme.appMuted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(theme.appControl)
                        )
                        .overlay(
                            Capsule().strokeBorder(theme.appBorder, lineWidth: 1)
                        )
                }

                ForEach(entry.senses) { sense in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(sense.partOfSpeech)
                                .font(theme.font(size: 11, weight: .medium, italic: true))
                                .foregroundColor(theme.accent)
                            Text(sense.definition)
                                .font(theme.font(size: 12.5))
                                .foregroundColor(theme.appText)
                                .textSelection(.enabled)
                        }
                        if !sense.example.isEmpty {
                            Text(sense.example)
                                .font(theme.font(size: 12))
                                .foregroundColor(theme.appMuted)
                                .textSelection(.enabled)
                        }
                        if !sense.translatedExample.isEmpty {
                            Text(sense.translatedExample)
                                .font(theme.font(size: 12))
                                .foregroundColor(theme.appMuted.opacity(0.85))
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(12)
            .background(cardBackground)
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: max(6, theme.appRadius - 1), style: .continuous)
            .fill(theme.appSidebar.opacity(0.65))
            .overlay(
                RoundedRectangle(cornerRadius: max(6, theme.appRadius - 1), style: .continuous)
                    .strokeBorder(theme.appBorder, lineWidth: 1)
            )
    }
}
