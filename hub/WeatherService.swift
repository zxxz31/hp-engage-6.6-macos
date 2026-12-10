import Foundation

struct DailyForecast: Identifiable {
    let id = UUID()
    let dayLabel: String
    let tempMax: Int
    let tempMin: Int
    let symbol: String
}

struct WeatherData {
    var city: String = "上海"
    var temperature: Int = 18
    var apparentTemp: Int = 17
    var tempMax: Int = 21
    var tempMin: Int = 12
    var humidity: Int = 55
    var windSpeed: Int = 10
    var weatherCode: Int = 0
    var isDay: Bool = true
    var sunrise: Date? = nil
    var sunset: Date? = nil
    var daily: [DailyForecast] = []
    var lastUpdated: Date? = nil

    var description: String {
        switch weatherCode {
        case 0: return isDay ? "晴朗" : "晴夜"
        case 1, 2: return "多云"
        case 3: return "阴天"
        case 45, 48: return "雾"
        case 51, 53, 55: return "毛毛雨"
        case 61, 63, 65: return "降雨"
        case 66, 67: return "冻雨"
        case 71, 73, 75, 77: return "降雪"
        case 80, 81, 82: return "阵雨"
        case 85, 86: return "阵雪"
        case 95, 96, 99: return "雷阵雨"
        default: return "多云"
        }
    }

    var symbolName: String {
        Self.symbol(for: weatherCode, isDay: isDay)
    }

    static func symbol(for code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 61, 63, 65, 80, 81, 82: return "cloud.rain.fill"
        case 66, 67: return "cloud.sleet.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.sun.fill"
        }
    }
}

struct HubConfig: Codable {
    var city: String
    var latitude: Double?
    var longitude: Double?
}

final class WeatherService: ObservableObject {
    @Published var weather = WeatherData()
    @Published var isLoading = false

    static let presetCities: [(name: String, lat: Double, lon: Double)] = [
        ("上海", 31.2304, 121.4737),
        ("北京", 39.9042, 116.4074),
        ("深圳", 22.5431, 114.0579),
        ("广州", 23.1291, 113.2644),
        ("杭州", 30.2741, 120.1551),
        ("南京", 32.0603, 118.7969),
        ("成都", 30.5728, 104.0668),
        ("马鞍山", 31.6705, 118.5061)
    ]

    private var timer: Timer?
    private var config: HubConfig

    init() {
        self.config = Self.loadConfig()
        self.weather.city = config.city
    }

    static func configURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("HP66Hub", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("config.json")
    }

    static func loadConfig() -> HubConfig {
        let url = configURL()
        if let data = try? Data(contentsOf: url),
           let cfg = try? JSONDecoder().decode(HubConfig.self, from: data),
           !cfg.city.isEmpty {
            return cfg
        }
        let def = HubConfig(city: "上海", latitude: 31.2304, longitude: 121.4737)
        saveConfig(def)
        return def
    }

    static func saveConfig(_ cfg: HubConfig) {
        let url = configURL()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(cfg) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func start() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func setCity(_ name: String, lat: Double? = nil, lon: Double? = nil) {
        config = HubConfig(city: name, latitude: lat, longitude: lon)
        Self.saveConfig(config)
        DispatchQueue.main.async {
            self.weather.city = name
        }
        refresh()
    }

    func cyclePresetCity() {
        let names = Self.presetCities.map { $0.name }
        let nextIdx = ((names.firstIndex(of: config.city) ?? -1) + 1) % Self.presetCities.count
        let c = Self.presetCities[nextIdx]
        setCity(c.name, lat: c.lat, lon: c.lon)
    }

    func refresh() {
        // Reload config from disk in case user edited config.json manually
        let diskCfg = Self.loadConfig()
        if diskCfg.city != config.city || diskCfg.latitude != config.latitude {
            config = diskCfg
            DispatchQueue.main.async {
                self.weather.city = diskCfg.city
            }
        }

        if let lat = config.latitude, let lon = config.longitude {
            fetchForecast(city: config.city, lat: lat, lon: lon)
        } else {
            geocodeAndFetch(city: config.city)
        }
    }

    private func geocodeAndFetch(city: String) {
        guard let encoded = city.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(encoded)&count=1&language=zh&format=json") else {
            return
        }
        isLoading = true
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self = self,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]],
                  let first = results.first,
                  let lat = first["latitude"] as? Double,
                  let lon = first["longitude"] as? Double else {
                DispatchQueue.main.async { self?.isLoading = false }
                return
            }
            self.config.latitude = lat
            self.config.longitude = lon
            Self.saveConfig(self.config)
            self.fetchForecast(city: city, lat: lat, lon: lon)
        }.resume()
    }

    private func fetchForecast(city: String, lat: Double, lon: Double) {
        let urlStr = "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset&timezone=auto&forecast_days=7"
        guard let url = URL(string: urlStr) else { return }

        DispatchQueue.main.async { self.isLoading = true }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            defer { DispatchQueue.main.async { self?.isLoading = false } }
            guard let self = self,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let current = json["current"] as? [String: Any] else { return }

            var next = WeatherData()
            next.city = city
            next.temperature = Int(round((current["temperature_2m"] as? Double) ?? 20))
            next.apparentTemp = Int(round((current["apparent_temperature"] as? Double) ?? Double(next.temperature)))
            next.humidity = Int(round((current["relative_humidity_2m"] as? Double) ?? 50))
            next.windSpeed = Int(round((current["wind_speed_10m"] as? Double) ?? 0))
            next.weatherCode = (current["weather_code"] as? Int) ?? 0
            next.isDay = ((current["is_day"] as? Int) ?? 1) == 1
            next.lastUpdated = Date()

            if let daily = json["daily"] as? [String: Any],
               let dates = daily["time"] as? [String],
               let maxArr = daily["temperature_2m_max"] as? [Double],
               let minArr = daily["temperature_2m_min"] as? [Double],
               let codes = daily["weather_code"] as? [Int] {
                if let mx = maxArr.first, let mn = minArr.first {
                    next.tempMax = Int(round(mx))
                    next.tempMin = Int(round(mn))
                }
                let sunFmt = DateFormatter()
                sunFmt.dateFormat = "yyyy-MM-dd'T'HH:mm"
                if let srArr = daily["sunrise"] as? [String], let firstSR = srArr.first {
                    next.sunrise = sunFmt.date(from: firstSR)
                }
                if let ssArr = daily["sunset"] as? [String], let firstSS = ssArr.first {
                    next.sunset = sunFmt.date(from: firstSS)
                }
                let inFmt = DateFormatter()
                inFmt.dateFormat = "yyyy-MM-dd"
                let wdFmt = DateFormatter()
                wdFmt.locale = Locale(identifier: "zh_CN")
                wdFmt.dateFormat = "EEE"

                let count = min(7, min(dates.count, min(maxArr.count, min(minArr.count, codes.count))))
                var items: [DailyForecast] = []
                for i in 0..<count {
                    let label: String
                    if i == 0 {
                        label = "今天"
                    } else if i == 1 {
                        label = "明天"
                    } else if let d = inFmt.date(from: dates[i]) {
                        label = wdFmt.string(from: d)
                    } else {
                        label = String(dates[i].suffix(5))
                    }
                    items.append(DailyForecast(
                        dayLabel: label,
                        tempMax: Int(round(maxArr[i])),
                        tempMin: Int(round(minArr[i])),
                        symbol: WeatherData.symbol(for: codes[i], isDay: true)
                    ))
                }
                next.daily = items
            }

            DispatchQueue.main.async {
                self.weather = next
            }
        }.resume()
    }
}
