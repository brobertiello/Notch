import SwiftUI

/// Settings › Home: where the Today card's weather comes from.
struct HomeSettingsPane: View {
    let weather: WeatherService

    @State private var city = ""
    @State private var isLooking = false
    @State private var notFound = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Current location") {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(weather.location.name)
                        Text(Self.coordinates(weather.location))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                HStack {
                    TextField("City", text: $city, prompt: Text("e.g. Cupertino, CA"))
                        .onSubmit(lookUp)
                        .onChange(of: city) { notFound = false }
                    if isLooking {
                        ProgressView().controlSize(.small)
                    }
                    Button("Look up", action: lookUp)
                        .disabled(trimmedCity.isEmpty || isLooking)
                }
                if notFound {
                    Label("Not found — try adding a state or country.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Weather")
            } footer: {
                Text("Temperatures are shown in °F. Weather comes from Open-Meteo; the city is looked up with Apple Maps, without location access.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var trimmedCity: String { city.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func lookUp() {
        let query = trimmedCity
        guard !query.isEmpty, !isLooking else { return }
        isLooking = true
        notFound = false
        Task {
            let found = await WeatherService.lookUp(query)
            isLooking = false
            if let found {
                weather.setLocation(found)
                city = ""
            } else {
                notFound = true
            }
        }
    }

    private static func coordinates(_ location: WeatherLocation) -> String {
        let lat = abs(location.latitude).formatted(.number.precision(.fractionLength(2)))
        let long = abs(location.longitude).formatted(.number.precision(.fractionLength(2)))
        return "\(lat)° \(location.latitude >= 0 ? "N" : "S"), \(long)° \(location.longitude >= 0 ? "E" : "W")"
    }
}
