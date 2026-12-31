// Personal Pear Review additions. No mounted disks are changed.
import Foundation

enum VolumeCapacityTests {
    static func run() {
        let sample = VolumeCapacity(total: 100, available: 20, important: 35)
        precondition(sample?.used == 65 && sample?.available == 20 && sample?.purgeable == 15)
        precondition(sample?.fractionUsed == 0.65)
        for estimate: Int64? in [nil, .min, 0, 10, 20, 101, .max] {
            let basic = VolumeCapacity(total: 100, available: 20, important: estimate)
            precondition(basic?.used == 80 && basic?.purgeable == 0)
        }
        precondition(VolumeCapacity(total: 100, available: 0, important: nil)?.fractionUsed == 1)
        precondition(VolumeCapacity(total: 100, available: 100, important: nil)?.fractionUsed == 0)
        let huge = VolumeCapacity(total: .max, available: 0, important: .max)
        precondition(huge?.purgeable == .max && huge?.fractionUsed == 0)
        for capacity: Int? in [nil, .min, 0] {
            precondition(VolumeCapacity(total: capacity, available: 0, important: nil) == nil)
        }
        for available: Int? in [nil, .min, 101, .max] {
            precondition(VolumeCapacity(total: 100, available: available, important: 10) == nil)
        }
        let paths = ["/", "/", "/System/Volumes/Data", "/Volumes/Drive 10", "/Volumes/.hidden",
                     "/Volumes/Drive 2", "/Volumes/Drive 2", "/Volumes/Drive 2/nested"]
        let urls = paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
        precondition(VolumeMounts.visible(in: urls).map(\.path) == ["/", "/Volumes/Drive 2", "/Volumes/Drive 10"])
        precondition(VolumeMounts.visible(in: []).map(\.path) == ["/"])
        print("PASS: disk capacity bounds, reclaimable space, startup disk and visible mount points")
    }
}
