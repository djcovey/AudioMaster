@preconcurrency import CoreBluetooth
import Foundation

/// Finds an SVS subwoofer over Bluetooth and exchanges messages with it.
@MainActor
public final class BluetoothSubwoofer: NSObject, SubwooferLink {
    private static let service = CBUUID(string: "1FEE6ACF-A826-4E37-9635-4D8A01642C5D")
    private static let channel = CBUUID(string: "6409D79D-CD28-479C-A639-92F9E1948B43")

    public var onData: (Data) -> Void = { _ in }
    public var onLost: () -> Void = {}
    /// Made on first use, because that's when iOS asks for permission.
    private var central: CBCentralManager?
    private var sub: CBPeripheral?
    private var channel: CBCharacteristic?
    private var opening: CheckedContinuation<Void, any Error>?
    private var attempt = 0

    public override init() {}

    public func open() async throws {
        close()
        attempt += 1
        let mine = attempt
        try await withCheckedThrowingContinuation { (resume: CheckedContinuation<Void, any Error>) in
            opening = resume
            if let central { begin(central) } else { central = CBCentralManager(delegate: self, queue: .main) }
        }
        if mine != attempt { throw CancellationError() }
    }

    public func send(_ message: Data) throws {
        guard let sub, let channel else { throw SubwooferError.lost }
        sub.writeValue(message, for: channel, type: channel.properties.contains(.write) ? .withResponse : .withoutResponse)
    }

    public func close() {
        attempt += 1
        finish(.failure(CancellationError()))
        letGo()
    }

    private func letGo() {
        if let central, central.state == .poweredOn {
            central.stopScan()
            if let sub { central.cancelPeripheralConnection(sub) }
        }
        sub?.delegate = nil
        sub = nil
        channel = nil
    }

    private func begin(_ central: CBCentralManager) {
        guard opening != nil else { return }
        switch central.state {
        case .poweredOn:
            central.scanForPeripherals(withServices: [Self.service])
            // The clock starts here, so it doesn't run out while iOS is asking for permission.
            let mine = attempt
            Task {
                try? await Task.sleep(for: .seconds(12))
                if mine == attempt { fail(.notFound) }
            }
        case .poweredOff: fail(.bluetoothOff)
        case .unauthorized: fail(.notAllowed)
        case .unsupported: fail(.noBluetooth)
        default: break // Still starting.
        }
    }

    private func fail(_ error: SubwooferError) {
        guard opening != nil else { return }
        letGo()
        finish(.failure(error))
    }

    private func finish(_ result: Result<Void, any Error>) {
        let resume = opening
        opening = nil
        resume?.resume(with: result)
    }

    private func dropped() {
        if opening != nil { return fail(.notFound) }
        letGo()
        onLost()
    }
}

// Everything arrives on the main queue, because that's the one given to the central manager.
extension BluetoothSubwoofer: CBCentralManagerDelegate, CBPeripheralDelegate {
    public nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            if opening != nil { begin(central) } else if central.state != .poweredOn, sub != nil { dropped() }
        }
    }

    public nonisolated func centralManager(_ central: CBCentralManager, didDiscover found: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        MainActor.assumeIsolated {
            guard opening != nil, sub == nil else { return }
            central.stopScan()
            sub = found
            found.delegate = self
            central.connect(found)
        }
    }

    public nonisolated func centralManager(_ central: CBCentralManager, didConnect found: CBPeripheral) {
        MainActor.assumeIsolated { if found === sub { found.discoverServices([Self.service]) } }
    }

    public nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect found: CBPeripheral, error: (any Error)?) {
        MainActor.assumeIsolated { if found === sub { dropped() } }
    }

    public nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral found: CBPeripheral, error: (any Error)?) {
        MainActor.assumeIsolated { if found === sub { dropped() } }
    }

    public nonisolated func peripheral(_ found: CBPeripheral, didDiscoverServices error: (any Error)?) {
        MainActor.assumeIsolated {
            guard found === sub else { return }
            guard let service = found.services?.first(where: { $0.uuid == Self.service }) else { return fail(.noReply) }
            found.discoverCharacteristics([Self.channel], for: service)
        }
    }

    public nonisolated func peripheral(_ found: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        MainActor.assumeIsolated {
            guard found === sub else { return }
            guard let match = service.characteristics?.first(where: { $0.uuid == Self.channel }) else { return fail(.noReply) }
            channel = match
            found.setNotifyValue(true, for: match)
        }
    }

    public nonisolated func peripheral(_ found: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: (any Error)?) {
        MainActor.assumeIsolated {
            guard found === sub, opening != nil else { return }
            if characteristic.isNotifying { finish(.success(())) } else { fail(.noReply) }
        }
    }

    public nonisolated func peripheral(_ found: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        MainActor.assumeIsolated { if found === sub, let data = characteristic.value { onData(data) } }
    }
}
