import SwiftUI

struct RootShellView: View {
    @State private var selectedSection: AppSection = .bibliotheque

    var body: some View {
        TabView(selection: $selectedSection) {
            ForEach(AppSection.allCases) { section in
                Tab(section.title, systemImage: section.systemImage, value: section) {
                    NavigationStack {
                        SectionShellView(section: section)
                    }
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tint(EditorialPalette.encre)
    }
}

private struct SectionShellView: View {
    let section: AppSection

    var body: some View {
        ZStack {
            EditorialPalette.papier
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: section.systemImage)
                            .font(.system(size: 28, weight: .regular))
                            .foregroundColor(EditorialPalette.encre)
                            .accessibilityHidden(true)

                        Text(section.emptyStateTitle)
                            .font(.system(.title3, design: .serif))
                            .fontWeight(.medium)
                            .foregroundColor(EditorialPalette.encre)

                        Text(section.emptyStateDescription)
                            .font(.body)
                            .foregroundColor(EditorialPalette.pierre)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(EditorialPalette.surfaceElevee)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(EditorialPalette.bordure, lineWidth: 1)
                    )
                    .accessibilityElement(children: .combine)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 24)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(section.title)
        .toolbarBackground(EditorialPalette.papier, for: .navigationBar)
    }
}
