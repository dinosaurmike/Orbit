import CoreBluetooth
import Foundation
import Observation

/// Talks to the neck's ESP32 over Bluetooth Low Energy, with the unmodified Orbit firmware (see
/// docs/NECK_PROTOCOL.md). The first time it scans for the neck's service and remembers what it found;
/// after that it asks iOS for a standing connection, which completes by itself whenever the neck is
/// switched on or comes back in range.
@Observable
final class NeckLink: NSObject {
    static let service = CBUUID(string: "4f726269-742d-4e65-636b-000000000001")
    static let command = CBUUID(string: "4f726269-742d-4e65-636b-000000000002")
    static let version = CBUUID(string: "4f726269-742d-4e65-636b-000000000003")
    static let update = CBUUID(string: "4f726269-742d-4e65-636b-000000000004")

    enum State: Equatable { case off, unauthorized, bluetoothOff, unsupported, searching, connecting, connected, updating, notANeck }

    private(set) var state = State.off
    /// The neck's firmware version (0 = unknown, 1 = the first one, which can't report it).
    private(set) var firmware = 0
    private(set) var updateProgress = 0.0
    private(set) var updateNote = ""
    var connected: Bool { state == .connected || state == .updating }

    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var neck: CBPeripheral?
    @ObservationIgnored private var commandChar: CBCharacteristic?
    @ObservationIgnored private var versionChar: CBCharacteristic?
    @ObservationIgnored private var updateChar: CBCharacteristic?
    @ObservationIgnored private var pending: String?          // only the newest move matters
    @ObservationIgnored private var waiter: CheckedContinuation<Data, Error>?
    @ObservationIgnored private var updateTask: Task<Void, Never>?

    init(settings: Settings) { self.settings = settings }

    func start() {
        if central == nil {
            // Creating the manager is what makes iOS ask for Bluetooth, so it waits until the neck is on
            central = CBCentralManager(delegate: self, queue: .main)
        } else {
            connectOrScan()
        }
    }

    func stop() {
        updateTask?.cancel()
        central?.stopScan()
        if let neck { central?.cancelPeripheralConnection(neck) }
        clear()
        neck = nil
        central = nil
        state = .off
    }

    /// Forget the remembered neck and look for one again (after swapping the ESP32).
    func forget() {
        settings.neckAddress = ""
        if let neck { central?.cancelPeripheralConnection(neck) }
        neck = nil
        clear()
        connectOrScan()
    }

    func send(_ line: String) {
        pending = line
        flush()
    }

    private func flush() {
        guard state == .connected, let neck, let commandChar, let line = pending else { return }
        guard neck.canSendWriteWithoutResponse else { return }  // called again once there's room
        pending = nil
        neck.writeValue(Data(line.utf8), for: commandChar, type: .withoutResponse)
    }

    private func clear() {
        commandChar = nil
        versionChar = nil
        updateChar = nil
        pending = nil
        waiter?.resume(throwing: OrbitError(tr("the neck disconnected", "der Neck hat die Verbindung getrennt")))
        waiter = nil
    }

    private func connectOrScan() {
        guard let central, neck == nil || neck?.state == .disconnected else { return }
        switch central.state {
        case .poweredOn: break
        case .unauthorized: state = .unauthorized; return
        case .unsupported: state = .unsupported; return
        default: state = .bluetoothOff; return
        }
        if let id = UUID(uuidString: settings.neckAddress), let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(known)
        } else if let already = central.retrieveConnectedPeripherals(withServices: [Self.service]).first {
            connect(already)
        } else {
            state = .searching
            central.scanForPeripherals(withServices: [Self.service])
        }
    }

    private func connect(_ peripheral: CBPeripheral) {
        neck = peripheral
        peripheral.delegate = self
        state = .connecting
        central?.connect(peripheral)   // never times out: iOS connects as soon as the neck answers
    }

    private func ready() {
        state = .connected
        flush()
    }

    // MARK: Updating the firmware

    /// The neck firmware inside the app, recognised by the version tag it carries.
    @ObservationIgnored private(set) lazy var bundled: (version: Int, data: Data)? = {
        guard let url = Bundle.main.url(forResource: "orbit_neck", withExtension: "bin"),
              let data = try? Data(contentsOf: url), let version = Self.firmwareVersion(in: data) else { return nil }
        return (version, data)
    }()

    static func firmwareVersion(in data: Data) -> Int? {
        guard let tag = data.range(of: Data("ORBIT_NECK_VERSION=".utf8)) else { return nil }
        let digits = data[tag.upperBound...].prefix(6).prefix { (48...57).contains($0) }
        return Int(String(decoding: digits, as: UTF8.self))
    }

    var updateAvailable: Bool { state == .connected && firmware > 1 && (bundled?.version ?? 0) > firmware }

    /// The update as packets: begin (with the size), the pieces, and "finished".
    static func updatePackets(_ data: Data, piece: Int) -> [Data] {
        let n = UInt32(data.count)
        var packets = [Data([1, UInt8(n & 255), UInt8(n >> 8 & 255), UInt8(n >> 16 & 255), UInt8(n >> 24)])]
        var at = data.startIndex
        while at < data.endIndex {
            let end = min(at + piece, data.endIndex)
            packets.append(Data([2]) + data[at..<end])
            at = end
        }
        packets.append(Data([3]))
        return packets
    }

    /// Sends the built-in firmware (about a minute). The neck checks it, restarts and reconnects.
    func updateFirmware() {
        guard let bundled, state == .connected, let neck, let updateChar else { return }
        state = .updating
        updateProgress = 0
        updateNote = tr("Sending…", "Sende …")
        updateTask = Task {
            do {
                let piece = (neck.maximumWriteValueLength(for: .withoutResponse) - 1).clamped(to: 20...508)
                let packets = Self.updatePackets(bundled.data, piece: piece)
                for (i, packet) in packets.enumerated() {
                    try Task.checkCancellation()
                    _ = try await wait { neck.writeValue(packet, for: updateChar, type: .withResponse) }
                    updateProgress = Double(i + 1) / Double(packets.count)
                }
                updateNote = tr("Checking…", "Prüfe …")
                let answer = String(decoding: try await wait { neck.readValue(for: updateChar) }, as: UTF8.self)
                guard answer.hasPrefix("done") else { throw OrbitError(answer.isEmpty ? "no answer" : answer) }
                firmware = bundled.version
                updateNote = tr("Updated to version \(bundled.version). The neck is restarting.", "Auf Version \(bundled.version) aktualisiert. Der Neck startet neu.")
            } catch {
                updateNote = tr("Update failed: \(error.localizedDescription). The neck keeps its old version.", "Update fehlgeschlagen: \(error.localizedDescription). Der Neck behält seine alte Version.")
                if neck.state == .connected { neck.writeValue(Data([4]), for: updateChar, type: .withResponse) }
            }
            if state == .updating { state = neck.state == .connected ? .connected : .connecting }
        }
    }

    private func wait(_ start: () -> Void) async throws -> Data {
        let timeout = Task {
            try await Task.sleep(for: .seconds(6))
            waiter?.resume(throwing: OrbitError(tr("the neck stopped answering", "der Neck antwortet nicht mehr")))
            waiter = nil
        }
        defer { timeout.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            waiter = continuation
            start()
        }
    }

    private func finish(_ result: Result<Data, Error>) {
        waiter?.resume(with: result)
        waiter = nil
    }
}

extension NeckLink: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn { clear() }
        connectOrScan()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        central.stopScan()
        settings.neckAddress = peripheral.identifier.uuidString
        connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        clear()
        guard peripheral == neck else { return }
        state = .connecting
        Task {
            try? await Task.sleep(for: .seconds(2))
            if peripheral == neck, self.central != nil, peripheral.state == .disconnected { self.central?.connect(peripheral) }
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        clear()
        guard peripheral == neck else { return }
        state = .connecting
        central.connect(peripheral)   // a standing request: it comes back by itself
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else { state = .notANeck; return }
        peripheral.discoverCharacteristics([Self.command, Self.version, Self.update], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            switch c.uuid {
            case Self.command: commandChar = c
            case Self.version: versionChar = c
            case Self.update: updateChar = c
            default: break
            }
        }
        guard commandChar != nil else { state = .notANeck; return }
        if let versionChar { peripheral.readValue(for: versionChar) } else { firmware = 1; ready() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if characteristic.uuid == Self.version {
            firmware = characteristic.value.flatMap { Int(String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1
            ready()
        } else if characteristic.uuid == Self.update {
            finish(error.map { .failure($0) } ?? .success(characteristic.value ?? Data()))
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if characteristic.uuid == Self.update { finish(error.map { .failure($0) } ?? .success(Data())) }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) { flush() }

    /// After a firmware update the neck's services may be new to iOS.
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        clear()
        state = .connecting
        peripheral.discoverServices([Self.service])
    }
}
