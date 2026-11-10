// ============================================================
// 内存口径（v1.9）：一个模型到底占了机器多少内存
// ============================================================
//
// 2026-11-10 用户报「读数不准」后重做的口径。两个计数器量的是两件不同的事：
//
//   · `ri_phys_footprint`（活动监视器同款）= **不可回收**：匿名 dirty + wired + Metal/GPU。
//     MLX（Splash）实测：footprint 约是 RSS 的两倍 —— 权重与 KV 在 Metal buffer 里，
//     那部分不进 RSS。所以旧注释「footprint 只有 RSS 三分之一」只对 mmap 型引擎成立，
//     对 MLX 正好反过来；拿 RSS 当驻留量会把最大的模型少算一半。
//
//   · `pti_resident_size`（RSS）= footprint + **映射进来的文件页**。
//     llama.cpp / Strata 的 `--mmap-experts` 把大部分专家留在 SSD，由文件缓存按需读；
//     这些页算 RSS、不算 footprint，而且**系统随时可以回收**。
//     实测（mmap 读一个 2 GiB 的临时文件）：RSS 涨 2 GiB，footprint 几乎不动。
//
// ⇒ 三个数，语义各不相同，界面上不许混用：
//     驻留 resident = footprint           不可回收，互斥判定与「占了多少」都看它
//     映射 mapped   = max(0, RSS − footprint)   文件缓存里的权重，可回收
//     未载入 unloaded = 权重体积 − resident − mapped   留在 SSD 上的部分
//
// 判定口径：能不能再拉一个模型看 resident + 预留；mapped 只是「现在缓存着」，
// 系统会为新的匿名页把它丢掉，所以它不进「已用」，只画在空闲区里提示。

import Foundation

struct TreeMemory {
    var footprintGiB: Double = 0
    var rssGiB: Double = 0
    /// 文件缓存里的权重映射（可回收）
    var mappedGiB: Double { max(0, rssGiB - footprintGiB) }
}

enum MemoryAccounting {

    /// 单进程物理占用（不可回收部分）
    static func footprintGiB(pid: pid_t) -> Double? {
        var info = rusage_info_current()
        let kr = withUnsafeMutablePointer(to: &info) { p -> Int32 in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rp in
                proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, rp)
            }
        }
        guard kr == 0 else { return nil }
        return Double(info.ri_phys_footprint) / 1_073_741_824
    }

    /// 单进程常驻集（含映射进来的文件页）
    static func rssGiB(pid: pid_t) -> Double? {
        var info = proc_taskinfo()
        let sz = Int32(MemoryLayout<proc_taskinfo>.stride)
        let got = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, sz)
        guard got == sz else { return nil }
        return Double(info.pti_resident_size) / 1_073_741_824
    }

    /// 进程**树**的两个计数器：启动器（python / bash 包装）自己只有几百 MB，
    /// 真正吃内存的是它的引擎子进程，只算监听端口的那个 pid 会得到一个空壳。
    static func tree(rootPid: pid_t) -> TreeMemory? {
        var seen = Set<pid_t>()
        var out = TreeMemory()
        var queue = [rootPid]
        var found = false
        while let pid = queue.popLast() {
            if seen.contains(pid) { continue }
            seen.insert(pid)
            if let f = footprintGiB(pid: pid) { out.footprintGiB += f; found = true }
            if let r = rssGiB(pid: pid) { out.rssGiB += r }
            let n = proc_listchildpids(pid, nil, 0)
            guard n > 0 else { continue }
            var kids = [pid_t](repeating: 0, count: Int(n))
            let got = proc_listchildpids(pid, &kids, Int32(kids.count * MemoryLayout<pid_t>.size))
            guard got > 0 else { continue }
            queue.append(contentsOf: kids.prefix(Int(got)))
        }
        return found ? out : nil
    }

    /// 纯函数：把「权重体积 + 两个实测计数器」拆成 驻留 / 映射 / 未载入。
    /// （自检直接喂合成数，不需要真的跑着引擎。）
    static func split(weightGiB: Double, footprintGiB: Double, rssGiB: Double)
        -> (resident: Double, mapped: Double, unloaded: Double) {
        let resident = max(0, footprintGiB)
        // 差值小于 0.5 GB 视为噪声（__TEXT / 共享库的页），别在界面上冒出「映射 0.1 GB」
        let raw = rssGiB - resident
        let mapped = raw > 0.5 ? raw : 0
        let unloaded = max(0, weightGiB - resident - mapped)
        return (resident, mapped, unloaded)
    }
}
