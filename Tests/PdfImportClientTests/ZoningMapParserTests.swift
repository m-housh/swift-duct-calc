import Foundation
import ManualDCore
import Testing

@testable import PdfImportClient

struct ZoningMapParserTests {
  private func fixture() throws -> String {
    try String(
      contentsOf: #require(
        Bundle.module.url(
          forResource: "cool-calc-zoning", withExtension: "txt", subdirectory: "Resources")),
      encoding: .utf8)
  }

  @Test
  func zoningRoomLoads() throws {
    let result = try CoolCalcParser.parseProject(fixture())
    #expect(result.project.name == "Example House")
    #expect(result.project.sensibleHeatRatio == 0.918)
    let expected: [(String, Double, Double)] = [
      ("1/2 Bath", 1952, 1050), ("Bathroom", 2376, 1138),
      ("Bedroom 1", 3923, 1621), ("Bedroom 2", 9413, 3794),
      ("kitchen", 6538, 5476), ("laundryRoom", 6289, 3282),
      ("livingRoom", 8995, 5549), ("Master Bedroom", 8731, 3879),
    ]
    #expect(result.rooms.count == expected.count)
    for (room, values) in zip(result.rooms, expected) {
      #expect(room.name == values.0)
      #expect(room.heatingLoad == values.1)
      #expect(room.coolingTotal == values.2)
      #expect(room.coolingSensible == nil)
      #expect(room.level?.rawValue == 1)
    }
  }

  @Test
  func repeatedNamesAcrossLevels() throws {
    let sections = try fixture().components(separatedBy: "INDIVIDUAL ROOM ANALYSIS")
    let mapParts = sections[0].components(separatedBy: "ZONING MAP")
    let text =
      mapParts[0].replacingOccurrences(of: "1,309", with: "2,618")
      + "ZONING MAP" + mapParts[1]
      + "ZONING MAP" + mapParts[1].replacingOccurrences(of: "Level 1", with: "Level 2")
      + "INDIVIDUAL ROOM ANALYSIS" + sections[1]
      + sections[1].replacingOccurrences(of: "Level 1", with: "Level 2")
    let result = try CoolCalcParser.parse(text)
    #expect(result.rooms.count == 16)
    #expect(result.rooms[0].name == "1/2 Bath (Level-1)")
    #expect(result.rooms[8].name == "1/2 Bath (Level-2)")
  }

  @Test
  func rejectsIncompleteOrInvalidTables() throws {
    let text = try fixture()
    let lines = text.components(separatedBy: .newlines)
    let invalidReports: [String] = [
      text.replacingOccurrences(of: "Bathroom", with: "Bedroom 1"),
      text.replacingOccurrences(of: "6,289", with: "6,28"),
      text.replacingOccurrences(of: "3,282", with: "0"),
      text.replacingOccurrences(of: "laundryRoom - Level:", with: "Missing - Level:"),
      text.replacingOccurrences(of: "SHR (equipment):", with: "Unknown:"),
      text.replacingOccurrences(of: "0.918", with: "1.2"),
      text.replacingOccurrences(of: "1,309", with: "2,309"),
      text.replacingOccurrences(
        of: "HVAC System: New System", with: "HVAC System: A\nHVAC System: B"),
      lines.filter { !$0.contains("Bedroom 2") }.joined(
        separator: "\n"),
      lines.filter { !$0.contains("Total ") }.joined(
        separator: "\n"),
    ]
    for invalid in invalidReports {
      #expect(throws: RoomImportError.self) { try CoolCalcParser.parse(invalid) }
    }
  }
}
