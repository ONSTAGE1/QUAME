#if canImport(CoreML) && canImport(Metal)
import Foundation
import CoreML
import Metal

/// What this Mac offers for local AI processing.
public struct SystemCapabilities: Sendable {
    public var gpuName: String?
    public var hasUnifiedMemory: Bool
    /// Memory the GPU can comfortably use, in bytes.
    public var gpuWorkingSetBytes: UInt64
    public var physicalMemoryBytes: UInt64
    public var processorCount: Int

    public static func detect() -> SystemCapabilities {
        let device = MTLCreateSystemDefaultDevice()
        return SystemCapabilities(gpuName: device?.name, hasUnifiedMemory: device?.hasUnifiedMemory ?? false,
                                  gpuWorkingSetBytes: device?.recommendedMaxWorkingSetSize ?? 0,
                                  physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory,
                                  processorCount: ProcessInfo.processInfo.activeProcessorCount)
    }
}

public enum ModelManagerError: Error, CustomStringConvertible {
    case notInstalled(String)
    case loadFailed(String, String)
    public var description: String {
        switch self {
        case .notInstalled(let name): return "The model “\(name)” is not installed."
        case .loadFailed(let name, let reason): return "The model “\(name)” could not be loaded: \(reason)"
        }
    }
}

/// Loads Core ML models from Rosina's Models folder on demand and unloads the
/// least recently used ones to keep memory in check.
///
/// Rosina's current AI features use Apple's built-in Vision models, which the
/// system manages itself; this manager is for custom Core ML models placed in
/// the Models folder.
public final class ModelManager: @unchecked Sendable {
    public let directory: URL
    /// How many models may stay loaded at once.
    public var maximumLoadedModels: Int
    private let lock = NSLock()
    private var loaded: [String: MLModel] = [:]
    private var recency: [String] = []

    public init(directory: URL, maximumLoadedModels: Int = 2) {
        self.directory = directory
        self.maximumLoadedModels = maximumLoadedModels
    }

    public func installedModels() -> [ModelRecord] { ModelRecord.scan(directory) }

    public var loadedModelNames: [String] {
        lock.lock(); defer { lock.unlock() }
        return recency
    }

    /// Returns the newest installed version of a model, loading it if needed.
    public func model(named name: String) throws -> MLModel {
        lock.lock(); defer { lock.unlock() }
        if let model = loaded[name] {
            recency.removeAll { $0 == name }
            recency.append(name)
            return model
        }
        guard let record = installedModels().first(where: { $0.name == name }) else {
            throw ModelManagerError.notInstalled(name)
        }
        do {
            // Source packages are compiled first; compiled models load directly.
            let compiled = record.url.pathExtension.lowercased() == "mlmodelc"
                ? record.url : try MLModel.compileModel(at: record.url)
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .all
            let model = try MLModel(contentsOf: compiled, configuration: configuration)
            loaded[name] = model
            recency.append(name)
            while recency.count > max(maximumLoadedModels, 1) {
                loaded.removeValue(forKey: recency.removeFirst())
            }
            return model
        } catch {
            throw ModelManagerError.loadFailed(name, error.localizedDescription)
        }
    }

    public func unload(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        loaded.removeValue(forKey: name)
        recency.removeAll { $0 == name }
    }

    public func unloadAll() {
        lock.lock(); defer { lock.unlock() }
        loaded.removeAll()
        recency.removeAll()
    }

    /// Memory currently used by Rosina, in bytes.
    public static func memoryFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }
}
#endif
