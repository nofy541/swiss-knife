import Foundation



enum FontPatcher {


    static func canPatch(data: Data) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count > 12 else { return false }
        let validSignatures: Set<UInt32> = [0x00010000, 0x74727565, 0x4F54544F, 0x74797031]
        guard validSignatures.contains(readUInt32(from: bytes, at: 0)) else { return false }
        let numTables = Int(bytes[4]) << 8 | Int(bytes[5])
        guard numTables > 0, 12 + numTables * 16 <= bytes.count else { return false }

        for index in 0..<numTables {
            let record = 12 + index * 16
            guard String(bytes: bytes[record..<(record + 4)], encoding: .ascii) == "name" else { continue }
            let offset = readUInt32(from: bytes, at: record + 8)
            let length = readUInt32(from: bytes, at: record + 12)
            guard length >= 6, UInt64(offset) + UInt64(length) <= UInt64(bytes.count) else { return false }
            return true
        }
        return false
    }



    /// Переписывает nameID 1/4/6 на `.AppleSystemUIFont` / `SFUI-Regular`.
    ///
    /// В отличие от предыдущей версии, таблица `name` пересобирается целиком:
    /// старый код писал `min(длина_нового_имени, длина_старого)` прямо поверх
    /// исходной строки, из-за чего получалось `.Appl` / `SFUI-Re`. Теперь новые
    /// строки добавляются в новую таблицу, поэтому имена сохраняются полностью.
    static func patch(data: Data) -> Data {
        globallogger.log(L("FontPatcher: Запуск анализа бинарного файла шрифта..."))
        let bytes = [UInt8](data)
        guard bytes.count > 12 else {
            globallogger.log(L("FontPatcher Ошибка: Размер файла слишком мал."))
            return data
        }

        let sfntVersion = readUInt32(from: bytes, at: 0)
        let validSignatures: Set<UInt32> = [0x00010000, 0x74727565, 0x4F54544F, 0x74797031]
        guard validSignatures.contains(sfntVersion) else {
            globallogger.log(L("FontPatcher: неподдерживаемый формат шрифта (сигнатура 0x%@).", String(sfntVersion, radix: 16)))
            return data
        }

        let numTables = Int(bytes[4]) << 8 | Int(bytes[5])
        guard numTables > 0, 12 + (numTables * 16) <= bytes.count else {
            globallogger.log(L("FontPatcher Ошибка: Некорректная таблица шрифта."))
            return data
        }

        var nameTableIndex: Int?
        var nameTableOffset: Int?
        var nameTableLength: Int?

        var headTableIndex: Int?
        var headTableOffset: Int?
        var headTableLength: Int?

        for i in 0..<numTables {
            let recordOffset = 12 + i * 16
            guard recordOffset + 16 <= bytes.count else { break }

            let tag = String(bytes: bytes[recordOffset..<(recordOffset + 4)], encoding: .ascii)
            let tableOffset = Int(readUInt32(from: bytes, at: recordOffset + 8))
            let tableLength = Int(readUInt32(from: bytes, at: recordOffset + 12))
            guard tableOffset >= 0, tableLength >= 0,
                  UInt64(tableOffset) + UInt64(tableLength) <= UInt64(bytes.count) else { continue }

            if tag == "name" {
                nameTableIndex = i
                nameTableOffset = tableOffset
                nameTableLength = tableLength
            } else if tag == "head" {
                headTableIndex = i
                headTableOffset = tableOffset
                headTableLength = tableLength
            }
        }

        guard let nameOffset = nameTableOffset,
              let nameLen = nameTableLength,
              nameOffset >= 0,
              nameLen >= 6,
              nameOffset + nameLen <= bytes.count else {
            globallogger.log(L("FontPatcher Ошибка: Таблица 'name' не найдена."))
            return data
        }

        let tableFormat = Int(bytes[nameOffset]) << 8 | Int(bytes[nameOffset + 1])
        guard tableFormat == 0 else {
            globallogger.log(L("FontPatcher Ошибка: неподдерживаемый формат таблицы 'name' (%@).", String(tableFormat)))
            return data
        }

        let nameCount = Int(bytes[nameOffset + 2]) << 8 | Int(bytes[nameOffset + 3])
        let stringStorageOffset = nameOffset + (Int(bytes[nameOffset + 4]) << 8 | Int(bytes[nameOffset + 5]))
        guard stringStorageOffset >= 0, stringStorageOffset <= bytes.count else {
            globallogger.log(L("FontPatcher Ошибка: Некорректное смещение строк в таблице 'name'."))
            return data
        }

        struct NameRecord {
            let platformID: UInt16
            let encodingID: UInt16
            let languageID: UInt16
            let nameID: UInt16
            let payload: [UInt8]
        }

        var records: [NameRecord] = []
        for j in 0..<nameCount {
            let recOffset = nameOffset + 6 + (j * 12)
            guard recOffset + 12 <= nameOffset + nameLen, recOffset + 12 <= bytes.count else { break }

            let platformID = UInt16(bytes[recOffset]) << 8 | UInt16(bytes[recOffset + 1])
            let encodingID = UInt16(bytes[recOffset + 2]) << 8 | UInt16(bytes[recOffset + 3])
            let languageID = UInt16(bytes[recOffset + 4]) << 8 | UInt16(bytes[recOffset + 5])
            let nameID = UInt16(bytes[recOffset + 6]) << 8 | UInt16(bytes[recOffset + 7])
            let strLength = Int(bytes[recOffset + 8]) << 8 | Int(bytes[recOffset + 9])
            let strOffset = Int(bytes[recOffset + 10]) << 8 | Int(bytes[recOffset + 11])
            let absStrPos = stringStorageOffset + strOffset

            var payload: [UInt8] = []
            if strLength > 0, absStrPos >= 0, absStrPos + strLength <= bytes.count {
                payload = Array(bytes[absStrPos..<(absStrPos + strLength)])
            }
            records.append(NameRecord(
                platformID: platformID,
                encodingID: encodingID,
                languageID: languageID,
                nameID: nameID,
                payload: payload
            ))
        }

        func encoded(_ text: String, platform: UInt16) -> [UInt8] {
            if platform == 0 || platform == 3 {
                var result: [UInt8] = []
                result.reserveCapacity(text.utf16.count * 2)
                for scalar in text.utf16 {
                    result.append(UInt8((scalar >> 8) & 0xFF))
                    result.append(UInt8(scalar & 0xFF))
                }
                return result
            }
            return Array(text.utf8)
        }

        var recordsOut: [UInt8] = []
        var storageOut: [UInt8] = []
        var patchedRecords = 0

        for rec in records {
            var payload = rec.payload
            if rec.nameID == 1 || rec.nameID == 4 || rec.nameID == 6 {
                let target = (rec.nameID == 6) ? "SFUI-Regular" : ".AppleSystemUIFont"
                payload = encoded(target, platform: rec.platformID)
                patchedRecords += 1
            }

            let length = min(payload.count, Int(UInt16.max))
            let offset = min(storageOut.count, Int(UInt16.max))
            recordsOut.append(contentsOf: [
                UInt8(rec.platformID >> 8), UInt8(rec.platformID & 0xFF),
                UInt8(rec.encodingID >> 8), UInt8(rec.encodingID & 0xFF),
                UInt8(rec.languageID >> 8), UInt8(rec.languageID & 0xFF),
                UInt8(rec.nameID >> 8), UInt8(rec.nameID & 0xFF),
                UInt8(length >> 8), UInt8(length & 0xFF),
                UInt8(offset >> 8), UInt8(offset & 0xFF)
            ])
            storageOut.append(contentsOf: payload.prefix(length))
        }

        guard patchedRecords > 0 else {
            globallogger.log(L("FontPatcher Ошибка: записи nameID 1/4/6 не найдены — файл не изменён."))
            return data
        }

        while storageOut.count % 4 != 0 {
            storageOut.append(0)
        }

        // stringOffset = 6 байт заголовка + 12 байт на каждую запись.
        let stringOffset = 6 + records.count * 12
        var newNameTable: [UInt8] = [
            0, 0,
            UInt8(records.count >> 8), UInt8(records.count & 0xFF),
            UInt8(stringOffset >> 8), UInt8(stringOffset & 0xFF)
        ]
        newNameTable.append(contentsOf: recordsOut)
        newNameTable.append(contentsOf: storageOut)

        // Новая таблица `name` добавляется в конец файла — старые оффсеты
        // остальных таблиц не трогаем.
        var out = bytes
        while out.count % 4 != 0 {
            out.append(0)
        }
        let newNameOffset = out.count
        out.append(contentsOf: newNameTable)

        if let idx = nameTableIndex {
            let dirRec = 12 + idx * 16
            writeUInt32(to: &out, at: dirRec + 8, value: UInt32(newNameOffset))
            writeUInt32(to: &out, at: dirRec + 12, value: UInt32(newNameTable.count))
            let newChecksum = calculateTableChecksum(bytes: out, offset: newNameOffset, length: newNameTable.count)
            writeUInt32(to: &out, at: dirRec + 4, value: newChecksum)
        }

        if let hIdx = headTableIndex,
           let hOff = headTableOffset,
           let hLen = headTableLength,
           hOff >= 0,
           hOff + 12 <= out.count,
           hOff + hLen <= out.count {
            out[hOff + 8] = 0
            out[hOff + 9] = 0
            out[hOff + 10] = 0
            out[hOff + 11] = 0

            let headChecksum = calculateTableChecksum(bytes: out, offset: hOff, length: hLen)
            writeUInt32(to: &out, at: 12 + hIdx * 16 + 4, value: headChecksum)

            var totalSum: UInt32 = 0
            let paddedTotal = ((out.count + 3) / 4) * 4
            for idx in stride(from: 0, to: paddedTotal, by: 4) {
                let b0 = UInt32(idx < out.count ? out[idx] : 0)
                let b1 = UInt32(idx + 1 < out.count ? out[idx + 1] : 0)
                let b2 = UInt32(idx + 2 < out.count ? out[idx + 2] : 0)
                let b3 = UInt32(idx + 3 < out.count ? out[idx + 3] : 0)
                totalSum = totalSum &+ ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
            }

            let adjustment: UInt32 = 0xB1B0AFBA &- totalSum
            out[hOff + 8] = UInt8((adjustment >> 24) & 0xFF)
            out[hOff + 9] = UInt8((adjustment >> 16) & 0xFF)
            out[hOff + 10] = UInt8((adjustment >> 8) & 0xFF)
            out[hOff + 11] = UInt8(adjustment & 0xFF)
        }

        globallogger.log(L("FontPatcher: обновлено записей name — %@; контрольные суммы пересчитаны.", String(patchedRecords)))
        return Data(out)
    }
}



private extension FontPatcher {
    static func readUInt32(from bytes: [UInt8], at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { return 0 }
        return (UInt32(bytes[offset]) << 24) |
              (UInt32(bytes[offset + 1]) << 16) |
              (UInt32(bytes[offset + 2]) << 8) |
              UInt32(bytes[offset + 3])
    }

    static func writeUInt32(to bytes: inout [UInt8], at offset: Int, value: UInt32) {
        guard offset >= 0, offset + 4 <= bytes.count else { return }
        bytes[offset] = UInt8((value >> 24) & 0xFF)
        bytes[offset + 1] = UInt8((value >> 16) & 0xFF)
        bytes[offset + 2] = UInt8((value >> 8) & 0xFF)
        bytes[offset + 3] = UInt8(value & 0xFF)
    }

    static func calculateTableChecksum(bytes: [UInt8], offset: Int, length: Int) -> UInt32 {
        var sum: UInt32 = 0
        guard offset >= 0, offset <= bytes.count else { return 0 }
        let safeLength = max(0, min(length, bytes.count - offset))
        let paddedLength = ((safeLength + 3) / 4) * 4
        for i in stride(from: 0, to: paddedLength, by: 4) {
            let b0 = UInt32(offset + i < bytes.count ? bytes[offset + i] : 0)
            let b1 = UInt32(offset + i + 1 < bytes.count ? bytes[offset + i + 1] : 0)
            let b2 = UInt32(offset + i + 2 < bytes.count ? bytes[offset + i + 2] : 0)
            let b3 = UInt32(offset + i + 3 < bytes.count ? bytes[offset + i + 3] : 0)
            sum = sum &+ ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
        }
        return sum
    }
}
