import Foundation
import SwiftUI

struct DailyForecast: Identifiable {
    let id = UUID()
    let dayLabel: String
    let tempMax: Int
    let tempMin: Int
    let rainChance: Int
    let symbol: String
}

struct HourlyForecast: Identifiable {
    let id = UUID()
    let hourLabel: String
    let temp: Int
    let rainChance: Int
    let symbol: String
}

struct WeatherData {
    var city: String = "上海"
    var temperature: Int = 14
    var apparentTemp: Int = 12
    var tempMax: Int = 16
    var tempMin: Int = 8
    var humidity: Int = 55
    var windSpeed: Int = 10
    var currentRainChance: Int = 0
    var pm25: Int? = nil
    var usAQI: Int? = nil
    var weatherCode: Int = 0
    var isDay: Bool = true
    var sunrise: Date? = nil
    var sunset: Date? = nil
    var daily: [DailyForecast] = []
    var hourly: [HourlyForecast] = []
    var lastUpdated: Date? = nil

    var lastUpdatedText: String {
        guard let d = lastUpdated else { return "--:--" }
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt.string(from: d)
    }

    // US EPA Air Quality categorization based on US AQI / PM2.5
    var airQualityLabel: String {
        if let aqi = usAQI {
            switch aqi {
            case ..<51: return "优"
            case 51..<101: return "良"
            case 101..<151: return "轻度"
            case 151..<201: return "中度"
            default: return "重度"
            }
        }
        guard let p = pm25 else { return "" }
        switch p {
        case ..<13: return "优"
        case 13..<36: return "良"
        case 36..<56: return "轻度"
        case 56..<151: return "中度"
        default: return "重度"
        }
    }

    var airQualityColor: Color {
        let aqi = usAQI ?? (pm25.map { $0 * 2 } ?? 30)
        switch aqi {
        case ..<51: return Color(red: 0.20, green: 0.88, blue: 0.52)   // Green
        case 51..<101: return Color(red: 1.0, green: 0.84, blue: 0.28) // Yellow
        case 101..<151: return Color(red: 1.0, green: 0.60, blue: 0.20) // Orange
        case 151..<201: return Color(red: 1.0, green: 0.32, blue: 0.34) // Red
        default: return Color(red: 0.78, green: 0.36, blue: 0.96)       // Purple
        }
    }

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
        let diskCfg = Self.loadConfig()
        if diskCfg.city != config.city || diskCfg.latitude != config.latitude {
            config = diskCfg
            DispatchQueue.main.async {
                self.weather.city = diskCfg.city
            }
        }

        if let lat = config.latitude, let lon = config.longitude {
            fetchAllInternationalData(city: config.city, lat: lat, lon: lon)
        } else {
            geocodeAndFetch(city: config.city)
        }
    }

    private func geocodeAndFetch(city: String) {
        guard let encoded = city.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(encoded)&count=1&language=zh&format=json") else {
            return
        }
        DispatchQueue.main.async { self.isLoading = true }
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
            self.fetchAllInternationalData(city: city, lat: lat, lon: lon)
        }.resume()
    }

    /// Fetches international weather (NOAA GFS Global) + international air quality (ECMWF CAMS PM2.5 / US AQI)
    private func fetchAllInternationalData(city: String, lat: Double, lon: Double) {
        let forecastURLStr = "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m&hourly=temperature_2m,weather_code,precipitation_probability&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset&timezone=auto&forecast_days=7&models=gfs_seamless"
        let aqURLStr = "https://air-quality-api.open-meteo.com/v1/air-quality?latitude=\(lat)&longitude=\(lon)&current=pm2_5,us_aqi&timezone=auto"

        guard let forecastURL = URL(string: forecastURLStr),
              let aqURL = URL(string: aqURLStr) else { return }

        DispatchQueue.main.async { self.isLoading = true }

        let group = DispatchGroup()
        var forecastJSON: [String: Any]? = nil
        var aqJSON: [String: Any]? = nil

        group.enter()
        URLSession.shared.dataTask(with: forecastURL) { data, _, _ in
            if let data = data {
                forecastJSON = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            }
            group.leave()
        }.resume()

        group.enter()
        URLSession.shared.dataTask(with: aqURL) { data, _, _ in
            if let data = data {
                aqJSON = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            }
            group.leave()
        }.resume()

        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            self.isLoading = false
            guard let json = forecastJSON,
                  let current = json["current"] as? [String: Any] else { return }

            var next = self.weather
            next.city = city
            next.temperature = Int(round((current["temperature_2m"] as? Double) ?? 15))
            next.apparentTemp = Int(round((current["apparent_temperature"] as? Double) ?? Double(next.temperature)))
            next.humidity = Int(round((current["relative_humidity_2m"] as? Double) ?? 50))
            next.windSpeed = Int(round((current["wind_speed_10m"] as? Double) ?? 0))
            next.weatherCode = (current["weather_code"] as? Int) ?? 0
            next.isDay = ((current["is_day"] as? Int) ?? 1) == 1
            next.lastUpdated = Date()

            // Parse CAMS international air quality (PM2.5 & US AQI)
            if let aqCur = aqJSON?["current"] as? [String: Any] {
                if let p25 = aqCur["pm2_5"] as? Double {
                    next.pm25 = Int(round(p25))
                }
                if let aqi = aqCur["us_aqi"] as? Double {
                    next.usAQI = Int(round(aqi))
                } else if let aqiInt = aqCur["us_aqi"] as? Int {
                    next.usAQI = aqiInt
                }
            }

            // Parse 7-day daily forecast + sunrise/sunset + daily rain probability
            if let daily = json["daily"] as? [String: Any],
               let dates = daily["time"] as? [String],
               let maxArr = daily["temperature_2m_max"] as? [Double],
               let minArr = daily["temperature_2m_min"] as? [Double],
               let codes = daily["weather_code"] as? [Int] {
                let rainArr = (daily["precipitation_probability_max"] as? [Any])?.map { ($0 as? NSNumber)?.intValue ?? 0 } ?? []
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
                    let rainPct = i < rainArr.count ? rainArr[i] : 0
                    items.append(DailyForecast(
                        dayLabel: label,
                        tempMax: Int(round(maxArr[i])),
                        tempMin: Int(round(minArr[i])),
                        rainChance: rainPct,
                        symbol: WeatherData.symbol(for: codes[i], isDay: true)
                    ))
                }
                next.daily = items
            }

            // Parse Today Hourly forecast (now + next 12h in 2h steps = 7 points) + current rain chance
            if let hourly = json["hourly"] as? [String: Any],
               let times = hourly["time"] as? [String],
               let temps = hourly["temperature_2m"] as? [Double],
               let codes = hourly["weather_code"] as? [Int] {
                let hRain = (hourly["precipitation_probability"] as? [Any])?.map { ($0 as? NSNumber)?.intValue ?? 0 } ?? []
                let fmt = DateFormatter()
                fmt.dateFormat = "yyyy-MM-dd'T'HH:00"
                let curPrefix = fmt.string(from: Date())
                let startIdx = times.firstIndex(where: { $0 >= curPrefix }) ?? 0

                if startIdx < hRain.count {
                    next.currentRainChance = hRain[startIdx]
                } else if let firstDayRain = next.daily.first?.rainChance {
                    next.currentRainChance = firstDayRain
                }

                var hItems: [HourlyForecast] = []
                for step in 0..<7 {
                    let idx = startIdx + step * 2
                    if idx < times.count && idx < temps.count && idx < codes.count {
                        let hhStr = String(times[idx].suffix(5))
                        let hrInt = Int(hhStr.prefix(2)) ?? 12
                        let dayFlag = hrInt >= 6 && hrInt < 19
                        let label = (step == 0) ? "现在" : hhStr
                        let rainPct = idx < hRain.count ? hRain[idx] : 0
                        hItems.append(HourlyForecast(
                            hourLabel: label,
                            temp: Int(round(temps[idx])),
                            rainChance: rainPct,
                            symbol: WeatherData.symbol(for: codes[idx], isDay: dayFlag)
                        ))
                    }
                }
                next.hourly = hItems
            }

            self.weather = next
        }
    }
}
