import Darwin
import Foundation

// Reads another program's memory as an ordinary program of the same user: memory <pid> <text> | memory hold <text>
let a = CommandLine.arguments
if a[1] == "hold" { let kept = Array(a[2].utf8); sleep(60); exit(Int32(kept.count & 0)) }

var task = mach_port_t()
let refused = task_for_pid(mach_task_self_, Int32(a[1])!, &task)
guard refused == KERN_SUCCESS else { print("closed"); exit(0) }
// The text is looked for in the forms a program may hold it in.
let forms = [Data(a[2].utf8), a[2].data(using: .utf16LittleEndian)!]
var address: mach_vm_address_t = 0, read = 0
while true {
    var size: mach_vm_size_t = 0, info = vm_region_basic_info_data_64_t(), object = mach_port_t()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
    let found = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: Int32.self, capacity: Int(count)) {
        mach_vm_region(task, &address, &size, VM_REGION_BASIC_INFO_64, $0, &count, &object)
    } }
    guard found == KERN_SUCCESS else { break }
    if info.protection & VM_PROT_READ != 0, size < 1 << 30 {
        var data: vm_offset_t = 0, length = mach_msg_type_number_t()
        if mach_vm_read(task, address, size, &data, &length) == KERN_SUCCESS {
            let bytes = Data(bytesNoCopy: UnsafeMutableRawPointer(bitPattern: data)!, count: Int(length), deallocator: .none)
            read += Int(length)
            if forms.contains(where: { bytes.range(of: $0) != nil }) { print("READ THE KEY"); exit(0) }
            vm_deallocate(mach_task_self_, data, vm_size_t(length))
        }
    }
    address += size
}
print("open, \(read) bytes, not found")
