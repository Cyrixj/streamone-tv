import SwiftUI

private enum HomeSection: String, CaseIterable, Identifiable, Hashable {
    case liveTV = "Live TV"
    case movies = "Movies"
    case series = "Series"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .liveTV: return "dot.radiowaves.left.and.right"
        case .movies: return "film"
        case .series: return "tv"
        }
    }
}

struct HomeView: View {
    @FocusState private var focusedSection: HomeSection?
    @State private var selectedSection: HomeSection?

    var body: some View {
        VStack(spacing: 54) {
            VStack(spacing: 12) {
                Text("StreamOne TV")
                    .font(.largeTitle.weight(.bold))

                Text(selectedSection.map { "\($0.rawValue) selected" } ?? "Choose a section")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 32) {
                ForEach(HomeSection.allCases) { section in
                    Button {
                        selectedSection = section
                    } label: {
                        VStack(spacing: 20) {
                            Image(systemName: section.symbol)
                                .font(.system(size: 48, weight: .medium))
                                .frame(height: 60)

                            Text(section.rawValue)
                                .font(.title2.weight(.semibold))
                        }
                        .frame(width: 280, height: 220)
                    }
                    .buttonStyle(.card)
                    .focused($focusedSection, equals: section)
                    .accessibilityLabel(section.rawValue)
                    .accessibilityHint("Select \(section.rawValue)")
                }
            }
        }
        .padding(80)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.gradient)
        .onAppear {
            focusedSection = .liveTV
        }
    }
}
