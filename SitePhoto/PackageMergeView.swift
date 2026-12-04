import SwiftUI

struct PackageMergeView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    let summary: PackageMergeSummary
    let open: (UUID) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 13) {
                        Label(L.t("package.merged"), systemImage: "shippingbox.fill").font(.title2.bold())
                        Text(L.t("package.mergeDetail")).font(.footnote).foregroundStyle(Theme.muted)
                        HStack(spacing: 8) {
                            statistic(summary.added, "package.added", color: Theme.sage, id: "merge.added")
                            statistic(summary.duplicates, "package.duplicates", color: Theme.mist, id: "merge.duplicates")
                            statistic(summary.completed, "package.checksMerged", color: Theme.warning, id: "merge.completed")
                        }
                    }.padding(15).card()
                    ForEach(summary.sites) { site in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(site.job.title).font(.headline)
                            Label(L.f("count.photos", site.photos.count), systemImage: "photo.stack")
                                .font(.subheadline)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(L.f("count.photos", site.photos.count))
                                .accessibilityValue(String(site.photos.count))
                                .accessibilityIdentifier("merge.photoTotal")
                            if !site.photos.isEmpty {
                                HStack(spacing: 5) {
                                    ForEach(site.photos.prefix(4)) { shot in
                                        TileImage(image: self.store.thumbnail(shot, original: true, limit: 200),
                                                  width: 60, height: 54)
                                    }
                                }
                            }
                            ForEach(site.completed) { check in
                                Label(check.title, systemImage: "checkmark.circle.fill")
                                    .font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
                                    .accessibilityIdentifier("merge.check")
                            }
                            ActionButton(title: L.t("package.openSite"), icon: "arrow.forward", id: "merge.openSite") {
                                self.dismiss()
                                self.open(site.id)
                            }
                        }.padding(15).frame(maxWidth: .infinity, alignment: .leading).card()
                    }
                }.padding(16)
            }
            .foregroundStyle(Theme.text)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle(L.t("package.mergeTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.t("action.close")) { self.dismiss() }.accessibilityIdentifier("merge.close")
                }
            }
        }
    }

    private func statistic(_ count: Int, _ title: String, color: Color, id: String) -> some View {
        VStack(spacing: 3) {
            Text(count.formatted()).font(.system(size: 24, weight: .bold, design: .rounded))
            Text(L.t(title)).font(.caption2.weight(.medium)).multilineTextAlignment(.center)
        }
        .padding(6).frame(maxWidth: .infinity, minHeight: 64)
        .background(color, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.t(title))
        .accessibilityValue(String(count))
        .accessibilityIdentifier(id)
    }
}
