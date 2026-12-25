import SwiftUI

struct RootShellView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedSection: AppSection = .bibliotheque

    private var splitSelectionBinding: Binding<AppSection?> {
        Binding(
            get: { selectedSection },
            set: { newValue in
                if let newValue {
                    selectedSection = newValue
                }
            }
        )
    }

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                regularLayout
            } else {
                compactLayout
            }
        }
        .tint(EditorialPalette.encre)
    }

    private var compactLayout: some View {
        TabView(selection: $selectedSection) {
            ForEach(AppSection.allCases) { section in
                NavigationStack {
                    SectionShellView(section: section)
                }
                .tabItem {
                    Label(section.title, systemImage: section.systemImage)
                }
                .tag(section)
            }
        }
    }

    private var regularLayout: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: splitSelectionBinding) { section in
                Label(section.title, systemImage: section.systemImage)
                    .foregroundColor(EditorialPalette.encre)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background(EditorialPalette.papier)
            .navigationTitle("Liseuse")
        } detail: {
            SectionShellView(section: selectedSection)
        }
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
