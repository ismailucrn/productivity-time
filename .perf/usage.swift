import Darwin
import Foundation
// usage <seconds> <pid>...: what each process used within that time.
func read(_ pid: Int32) -> rusage_info_v6 {
    var info = rusage_info_v6()
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
    }
    if result != 0 { print("cannot read", pid, errno) }
    return info
}
var timebase = mach_timebase_info_data_t()
mach_timebase_info(&timebase)
let seconds = Double(CommandLine.arguments[1])!
let pids = CommandLine.arguments.dropFirst(2).map { Int32($0)! }
let before = pids.map(read)
Thread.sleep(forTimeInterval: seconds)
let after = pids.map(read)
for (a, b) in zip(before, after) {
    let ticks = Double(b.ri_user_time + b.ri_system_time - a.ri_user_time - a.ri_system_time)
    let cpu = ticks * Double(timebase.numer) / Double(timebase.denom) / 1e9 / seconds * 100
    let wakes = Double(b.ri_pkg_idle_wkups + b.ri_interrupt_wkups - a.ri_pkg_idle_wkups - a.ri_interrupt_wkups) / seconds
    print(String(format: "cpu %6.2f%%  Minstr/s %8.1f  wakeups/s %6.1f  energy %.1f mW  memory %6.1f -> %6.1f MB (peak %.1f)  written %.1f KB/min", cpu,
        Double(b.ri_instructions - a.ri_instructions) / seconds / 1e6, wakes, Double(b.ri_energy_nj &- a.ri_energy_nj) / seconds / 1e6,
        Double(a.ri_phys_footprint) / 1048576, Double(b.ri_phys_footprint) / 1048576, Double(b.ri_lifetime_max_phys_footprint) / 1048576,
        Double(b.ri_diskio_byteswritten - a.ri_diskio_byteswritten) / 1024 / seconds * 60))
}
