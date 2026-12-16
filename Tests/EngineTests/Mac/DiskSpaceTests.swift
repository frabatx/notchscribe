import EngineMac
import Testing

@Suite struct DiskSpaceTests {
    @Test func aNearlyFullDiskIsSaid() {
        #expect(lowDiskWarning(freeBytes: 13_000_000_000)?.hasPrefix("Disk almost full: 13 GB free") == true)
        #expect(lowDiskWarning(freeBytes: 25_000_000_000) == nil)
    }
}
