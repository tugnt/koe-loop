import SwiftUI

struct AudioCacheSettingsSection: View {
    let language: AppLanguage

    @State private var cacheSize: Int64?
    @State private var isClearing = false
    @State private var isConfirmingClear = false
    @State private var showsError = false

    private let cache = ReferenceAudioCache.shared

    var body: some View {
        Section(AppCopy.text("Audio cache", language: language)) {
            LabeledContent(AppCopy.text("Cached audio", language: language)) {
                Text(cacheSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Button(role: .destructive) {
                isConfirmingClear = true
            } label: {
                Text(AppCopy.text("Clear audio cache", language: language))
            }
            .disabled(cacheSize == 0 || isClearing)
        }
        .task { await refreshCacheSize() }
        .confirmationDialog(
            AppCopy.text("Clear cached reference audio?", language: language),
            isPresented: $isConfirmingClear,
            titleVisibility: .visible
        ) {
            Button(AppCopy.text("Clear", language: language), role: .destructive) {
                Task { await clearCache() }
            }
            Button(AppCopy.text("Cancel", language: language), role: .cancel) {}
        } message: {
            Text(AppCopy.text("Audio in use will remain until the practice session ends.", language: language))
        }
        .alert(
            AppCopy.text("Audio cache unavailable", language: language),
            isPresented: $showsError
        ) {
            Button(AppCopy.text("OK", language: language), role: .cancel) {}
        } message: {
            Text(AppCopy.text("Couldn't manage the audio cache. Try again.", language: language))
        }
    }

    private func refreshCacheSize() async {
        do {
            cacheSize = try await cache.cacheSize()
        } catch {
            cacheSize = nil
            showsError = true
        }
    }

    private func clearCache() async {
        isClearing = true
        defer { isClearing = false }

        do {
            try await cache.clear()
            cacheSize = try await cache.cacheSize()
        } catch {
            cacheSize = try? await cache.cacheSize()
            showsError = true
        }
    }
}
