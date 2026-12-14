import Foundation
import ManualDCore
import Parsing

/// Newer MJ8 exports put room totals in zoning tables and only window graphs in the analysis.
enum ZoningMapParser {
  static func parse(_ text: String) throws -> Room.LoadImport {
    func matches(_ pattern: String, in value: String) throws -> [[String]] {
      let regex = try NSRegularExpression(pattern: pattern)
      return regex.matches(in: value, range: NSRange(value.startIndex..., in: value)).map { match in
        (1..<match.numberOfRanges).map {
          Range(match.range(at: $0), in: value).map { String(value[$0]) } ?? ""
        }
      }
    }
    func invalid() -> RoomImportError {
      RoomImportError(
        "The zoning tables do not contain a complete, readable set of room loads. Export one complete Cool Calc system and try again. No rooms were imported."
      )
    }
    func number(_ raw: String) throws -> Double {
      guard let value = try? ReportNumber().parse(raw) else { throw invalid() }
      return value
    }
    func level(_ raw: String) throws -> Room.Level {
      if raw == "Basement" { return .init(rawValue: -1) }
      guard let value = Int(raw.split(separator: " ").last ?? "") else { throw invalid() }
      return .init(rawValue: value)
    }
    func key(_ name: String, _ level: Room.Level) -> String {
      "\(level.rawValue):\(name.lowercased())"
    }

    let sections = text.components(separatedBy: "INDIVIDUAL ROOM ANALYSIS")
    guard text.contains("MJ8 Report"), sections.count == 2,
      text.components(separatedBy: "HVAC System:").count == 2,
      text.components(separatedBy: "LOAD CALCULATION TOTALS").count == 2,
      !text.contains("ROOM DETAIL")
    else { throw invalid() }
    let ratios = try matches(#"\bSHR(?: \(equipment\))?:[ \t]*(\S+)"#, in: sections[0])
    guard ratios.count == 1 else { throw invalid() }
    let shr = try number(ratios[0][0])
    guard shr > 0, shr <= 1 else { throw invalid() }

    var rooms: [Room.Create] = []
    var keys = Set<String>()
    var totalArea = 0.0
    let maps = sections[0].components(separatedBy: "ZONING MAP").dropFirst()
    guard !maps.isEmpty else { throw invalid() }
    for map in maps {
      let levels = try matches(#"^[ \t]*[–-][ \t]*(Basement|Level \d+)"#, in: map)
      guard levels.count == 1 else { throw invalid() }
      let roomLevel = try level(levels[0][0])
      let lines = map.components(separatedBy: .newlines)
      guard
        let headerIndex = lines.firstIndex(where: {
          $0.contains("Zone") && $0.contains("Room") && $0.contains("Heating (BTU/h)")
            && $0.contains("Cooling (BTU/h)") && $0.contains("Heating CFM")
            && $0.contains("Cooling CFM")
        }), let roomColumn = lines[headerIndex].range(of: "Room")
      else { throw invalid() }
      let offset = lines[headerIndex].distance(
        from: lines[headerIndex].startIndex, to: roomColumn.lowerBound)
      var foundTotal = false
      var area = 0.0
      var count = 0
      for line in lines.dropFirst(headerIndex + 1) {
        if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
        guard line.count > offset else { throw invalid() }
        // The optional zone label occupies its own column. Room names can contain spaces/numbers.
        let row = String(line.dropFirst(offset)).trimmingCharacters(in: .whitespaces)
        let fields = try matches(
          #"^(.+?)[ \t]{2,}(\S+)[ \t]+(\S+)[ \t]+(\S+)[ \t]+(\S+)[ \t]+(\S+)$"#, in: row)
        guard fields.count == 1 else { throw invalid() }
        let field = fields[0]
        let values = try field.dropFirst().map { try number($0) }
        if field[0] == "Total" {
          guard count > 0, abs(area - values[0]) <= Double(count + 1) * 0.5 else { throw invalid() }
          foundTotal = true
          break
        }
        guard values[2] > 0, keys.insert(key(field[0], roomLevel)).inserted else { throw invalid() }
        area += values[0]
        count += 1
        rooms.append(
          .init(
            name: field[0], level: roomLevel, heatingLoad: values[1], coolingTotal: values[2],
            registerCount: 1))
      }
      guard foundTotal else { throw invalid() }
      totalArea += area
    }

    // Graph-page room identities and system floor area catch missing tables or omitted rows.
    let analysis = try matches(
      #"(?m)^[ \t\f]*(.+?)\s+-\s+Level:[ \t]*(Basement|Level \d+)[ \t]*$"#, in: sections[1])
    let analysisKeys = try analysis.map { key($0[0], try level($0[1])) }
    guard analysisKeys.count == rooms.count, Set(analysisKeys) == keys else { throw invalid() }
    for label in ["Heated square footage:", "Cooled square footage:"] {
      let areas = try matches(label + #"[ \t]*(\S+)"#, in: sections[0])
      guard areas.count == 1,
        abs(totalArea - (try number(areas[0][0]))) <= Double(rooms.count + 1) * 0.5
      else { throw invalid() }
    }
    let nameCounts = Dictionary(grouping: rooms, by: { $0.name.lowercased() }).mapValues(\.count)
    var names = Set<String>()
    rooms = try rooms.map { room in
      let name =
        nameCounts[room.name.lowercased(), default: 0] > 1
        ? "\(room.name) (\(room.level!.label))" : room.name
      guard names.insert(name.lowercased()).inserted else { throw invalid() }
      return .init(
        name: name, level: room.level, heatingLoad: room.heatingLoad,
        coolingTotal: room.coolingTotal, registerCount: 1)
    }
    return .init(rooms: rooms, sensibleHeatRatio: shr)
  }
}
