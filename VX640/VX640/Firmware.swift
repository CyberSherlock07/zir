import Foundation

// Згенеровано скриптом tools/gen_ios_firmware.py з VX640_Desktop.py — адреси в tk_ui для кожної збірки прошивки.
// Не редагуйте вручну: значення мають збігатися з десктопною версією.

struct Param {
    let off: Int
    let cmd: Int
    let key: Int
    let max: Int
    let keyName: String
}

/// Адреси однієї збірки прошивки (збірку впізнаємо за розміром /usr/app/tk_ui).
struct Profile {
    let name: String
    let tkSize: Int
    let cave: Int
    let hook: Int
    let mb: Int
    let scr: Int
    let cfg: Int
    let gZoom: Int
    let gPip: Int
    let gRec: Int
    let gUiInitial: Int
    let gCanvas: Int
    let fSendCmdOp: Int
    let fSendCmdOpExt: Int
    let fModifyInt: Int
    let fUpdatePalette: Int
    let fUpdateZoom: Int
    let fGetCurPos: Int
    let fSetWifiHide: Int
    let fConfigSys: Int
    let fObjAddFlag: Int
    let fObjClearFlag: Int
    let hookOrig: UInt32
    let hookJal: UInt32
    let params: [String: Param]
    /// Код «поштової скриньки» (MIPS, little-endian), який записується у вільне місце tk_ui.
    let caveHex: String
    /// Скрипт для приладу: після ввімкнення сам ставить канал керування й відновлює WiFi/zoom/PIP/маску.
    let bootScript: String
}

enum FW {
    static let hosts = ["192.168.1.19", "169.254.1.1"]
    static let shellPort: UInt16 = 8643
    static let lvObjFlagsOff = 0x1C
    static let paramOrder = ["ir_pellate", "oled_brightness", "ir_brightness", "ir_contrast", "ir_dde"]

    static let profiles: [Profile] = [
        Profile(
            name: "HK640-20250708",
            tkSize: 1810988,
            cave: 0x44CC00,
            hook: 0x4120E0,
            mb: 0xA95FC0,
            scr: 0xA95FA0,
            cfg: 0xA95BB0,
            gZoom: 0x763308,
            gPip: 0xA94DE8,
            gRec: 0x7630F0,
            gUiInitial: 0x76310C,
            gCanvas: 0x7630BC,
            fSendCmdOp: 0x413F78,
            fSendCmdOpExt: 0x415A0C,
            fModifyInt: 0x40FF18,
            fUpdatePalette: 0x41931C,
            fUpdateZoom: 0x4194F4,
            fGetCurPos: 0x429B70,
            fSetWifiHide: 0x418AE4,
            fConfigSys: 0x410534,
            fObjAddFlag: 0x44BE40,
            fObjClearFlag: 0x44BA70,
            hookOrig: 0xC113094,
            hookJal: 0xC113300,
            params: [
                "ir_pellate": Param(off: 0x30, cmd: 0x11, key: 0x4458FC, max: 3, keyName: "ir_pellate"),
                "oled_brightness": Param(off: 0x34, cmd: 0xB, key: 0x445C28, max: 9, keyName: "oled_brightness"),
                "ir_brightness": Param(off: 0x38, cmd: 0xF, key: 0x4459DC, max: 9, keyName: "ir_brightness"),
                "ir_contrast": Param(off: 0x3C, cmd: 0x10, key: 0x445A60, max: 9, keyName: "ir_contrast"),
                "ir_dde": Param(off: 0x40, cmd: 0xE, key: 0x445974, max: 9, keyName: "ir_dde")
            ],
            caveHex: "a900083cc05f098d1600201100000000d8ffbd272400bfafc45f048dc85f058dcc5f068dd05f078ddc5f0a8d1000aaafe05f0a8d1400aaaf25c8200109f8200300000000a900083cd45f02adc05f00add85f0a8d01004a25d85f0aad2400bf8f2800bd279430110800000000",
            bootScript: bootHK640
        ),
        Profile(
            name: "HR640-20250606",
            tkSize: 1773212,
            cave: 0xA92B80,
            hook: 0x411F40,
            mb: 0xA92B00,
            scr: 0xA92AE0,
            cfg: 0xA926F0,
            gZoom: 0x75FF18,
            gPip: 0xA91918,
            gRec: 0x75FD00,
            gUiInitial: 0x75FD1C,
            gCanvas: 0x75FCCC,
            fSendCmdOp: 0x413DC4,
            fSendCmdOpExt: 0x415800,
            fModifyInt: 0x40FF28,
            fUpdatePalette: 0x4190FC,
            fUpdateZoom: 0x4192D4,
            fGetCurPos: 0x428A20,
            fSetWifiHide: 0x4188C4,
            fConfigSys: 0x410544,
            fObjAddFlag: 0x449D20,
            fObjClearFlag: 0x449950,
            hookOrig: 0xC11284C,
            hookJal: 0xC2A4AE0,
            params: [
                "ir_pellate": Param(off: 0x30, cmd: 0x11, key: 0x444A8C, max: 3, keyName: "ir_pellate"),
                "oled_brightness": Param(off: 0x34, cmd: 0xB, key: 0x444DB8, max: 9, keyName: "oled_brightness"),
                "ir_brightness": Param(off: 0x38, cmd: 0xF, key: 0x444B6C, max: 9, keyName: "ir_brightness"),
                "ir_contrast": Param(off: 0x3C, cmd: 0x10, key: 0x444BF0, max: 9, keyName: "ir_contrast"),
                "ir_dde": Param(off: 0x40, cmd: 0xE, key: 0x444B04, max: 9, keyName: "ir_dde")
            ],
            caveHex: "a900083c002b098d1600201100000000d8ffbd272400bfaf042b048d082b058d0c2b068d102b078d1c2b0a8d1000aaaf202b0a8d1400aaaf25c8200109f8200300000000a900083c142b02ad002b00ad182b0a8d01004a25182b0aad2400bf8f2800bd274c28110800000000",
            bootScript: bootHR640
        )
    ]

    /// Збірка прошивки під'єднаного приладу; змінюється лише під час під'єднання (select).
    private(set) static var cur: Profile = profiles[0]

    /// Обирає таблицю адрес за розміром tk_ui. false — такої збірки застосунок не знає.
    static func select(tkSize: Int) -> Bool {
        guard let p = profiles.first(where: { $0.tkSize == tkSize }) else { return false }
        cur = p
        return true
    }

    static var name: String { cur.name }
    static var tkSize: Int { cur.tkSize }
    static var cave: Int { cur.cave }
    static var hook: Int { cur.hook }
    static var mb: Int { cur.mb }
    static var scr: Int { cur.scr }
    static var cfg: Int { cur.cfg }
    static var gZoom: Int { cur.gZoom }
    static var gPip: Int { cur.gPip }
    static var gRec: Int { cur.gRec }
    static var gUiInitial: Int { cur.gUiInitial }
    static var gCanvas: Int { cur.gCanvas }
    static var fSendCmdOp: Int { cur.fSendCmdOp }
    static var fSendCmdOpExt: Int { cur.fSendCmdOpExt }
    static var fModifyInt: Int { cur.fModifyInt }
    static var fUpdatePalette: Int { cur.fUpdatePalette }
    static var fUpdateZoom: Int { cur.fUpdateZoom }
    static var fGetCurPos: Int { cur.fGetCurPos }
    static var fSetWifiHide: Int { cur.fSetWifiHide }
    static var fConfigSys: Int { cur.fConfigSys }
    static var fObjAddFlag: Int { cur.fObjAddFlag }
    static var fObjClearFlag: Int { cur.fObjClearFlag }
    static var hookOrig: UInt32 { cur.hookOrig }
    static var hookJal: UInt32 { cur.hookJal }
    static var params: [String: Param] { cur.params }
    static var caveHex: String { cur.caveHex }
    static var bootScript: String { cur.bootScript }

    /// Функції оболонки, які надсилаються в кожен сеанс /bin/sh на приладі.
    static func shellFuncs(pid: Int) -> String {
        return "P=\(pid); MB=\(mb)\n" + shellFuncsBody
    }

    private static let shellFuncsBody = #"""
pk(){ dd if=/proc/$P/mem bs=1 skip=$1 count=$2 2>/dev/null | hexdump -v -e '1/1 "%02x"'; echo; }
pw(){ printf "$2" | dd of=/proc/$P/mem bs=4 seek=$(($1/4)) conv=notrunc 2>/dev/null; }
rpc(){ pw $((MB+4)) "$2"; pw $MB "$1"; i=0; while [ $i -lt 120 ]; do [ "$(pk $MB 4)" = 00000000 ] && { pk $((MB+20)) 4; return 0; }; usleep 5000; i=$((i+1)); done; pw $MB '\x00\x00\x00\x00'; echo TIMEOUT; return 1; }
key(){ printf "$1" > /dev/input/event0; }
"""#
}

private let bootHK640 = #"""
#!/bin/sh
# VX640 Desktop: відновлення стану після ввімкнення приладу. Створено застосунком; вимикається в ньому ж.
ST=/usr/app/vx_state
[ -f $ST ] || exit 0
[ "$(ls -l /usr/app/tk_ui | awk '{print $5}')" = 1810988 ] || exit 0
i=0; P=; while [ $i -lt 90 ]; do P=$(pidof tk_ui); [ -n "$P" ] && break; sleep 1; i=$((i+1)); done
[ -n "$P" ] || exit 0
MB=11100096
pk(){ dd if=/proc/$P/mem bs=1 skip=$1 count=$2 2>/dev/null | hexdump -v -e '1/1 "%02x"'; echo; }
pw(){ printf "$2" | dd of=/proc/$P/mem bs=4 seek=$(($1/4)) conv=notrunc 2>/dev/null; }
rpc(){ pw $((MB+4)) "$2"; pw $MB "$1"; i=0; while [ $i -lt 400 ]; do [ "$(pk $MB 4)" = 00000000 ] && return 0; usleep 10000; i=$((i+1)); done; pw $MB '\x00\x00\x00\x00'; return 1; }
# чекаємо, доки інтерфейс повністю запуститься (ui_initial != 0)
i=0; while [ $i -lt 90 ]; do [ "$(pk 7745804 4)" != 00000000 ] && break; sleep 1; i=$((i+1)); done
sleep 4
[ "$(pidof tk_ui)" = "$P" ] || exit 0
H=$(pk 4268256 4); C=$(pk 4508672 108)
if [ "$H" = 9430110c ] && [ "$C" = 000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000 ]; then
  pw 4508672 '\xa9\x00\x08\x3c\xc0\x5f\x09\x8d\x16\x00\x20\x11\x00\x00\x00\x00\xd8\xff\xbd\x27\x24\x00\xbf\xaf\xc4\x5f\x04\x8d\xc8\x5f\x05\x8d\xcc\x5f\x06\x8d\xd0\x5f\x07\x8d\xdc\x5f\x0a\x8d\x10\x00\xaa\xaf\xe0\x5f\x0a\x8d\x14\x00\xaa\xaf\x25\xc8\x20\x01\x09\xf8\x20\x03\x00\x00\x00\x00\xa9\x00\x08\x3c\xd4\x5f\x02\xad\xc0\x5f\x00\xad\xd8\x5f\x0a\x8d\x01\x00\x4a\x25\xd8\x5f\x0a\xad\x24\x00\xbf\x8f\x28\x00\xbd\x27\x94\x30\x11\x08\x00\x00\x00\x00'
  [ "$(pk 4508672 108)" = a900083cc05f098d1600201100000000d8ffbd272400bfafc45f048dc85f058dcc5f068dd05f078ddc5f0a8d1000aaafe05f0a8d1400aaaf25c8200109f8200300000000a900083cd45f02adc05f00add85f0a8d01004a25d85f0aad2400bf8f2800bd279430110800000000 ] || exit 1
  pw 4268256 '\x00\x33\x11\x0c'
elif [ "$H" != 0033110c ]; then exit 1; fi
wifi=0; zoom=0; pip=0; rect=0
. $ST
[ "$wifi" = 1 ] && [ -z "$(pidof hostapd)" ] && { rpc '\x78\x3f\x41\x00' '\x0a\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00'; rpc '\xe4\x8a\x41\x00' '\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00'; }
[ "$zoom" = 1 ] && { rpc '\x70\x9b\x42\x00' '\xa0\x5f\xa9\x00\xa4\x5f\xa9\x00\x00\x00\x00\x00\x00\x00\x00\x00'; rpc '\x0c\x5a\x41\x00' '\x13\x00\x00\x00\x01\x00\x00\x00\xa0\x5f\xa9\x00\x08\x00\x00\x00'; rpc '\xf4\x94\x41\x00' '\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00'; }
[ "$zoom" = 2 ] && { rpc '\x70\x9b\x42\x00' '\xa0\x5f\xa9\x00\xa4\x5f\xa9\x00\x00\x00\x00\x00\x00\x00\x00\x00'; rpc '\x0c\x5a\x41\x00' '\x13\x00\x00\x00\x02\x00\x00\x00\xa0\x5f\xa9\x00\x08\x00\x00\x00'; rpc '\xf4\x94\x41\x00' '\x02\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00'; }
[ "$pip" = 1 ] && { pw 11095528 '\x01\x00\x00\x00'; rpc '\x78\x3f\x41\x00' '\x21\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00'; }
if [ "$rect" = 1 ]; then CV=$(pk 7745724 4); [ "$CV" != 00000000 ] && rpc '\x40\xbe\x44\x00' "$(echo $CV | sed 's/../\\x&/g')\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"; fi
exit 0
"""#

private let bootHR640 = #"""
#!/bin/sh
# VX640 Desktop: відновлення стану після ввімкнення приладу. Створено застосунком; вимикається в ньому ж.
ST=/usr/app/vx_state
[ -f $ST ] || exit 0
[ "$(ls -l /usr/app/tk_ui | awk '{print $5}')" = 1773212 ] || exit 0
i=0; P=; while [ $i -lt 90 ]; do P=$(pidof tk_ui); [ -n "$P" ] && break; sleep 1; i=$((i+1)); done
[ -n "$P" ] || exit 0
MB=11086592
pk(){ dd if=/proc/$P/mem bs=1 skip=$1 count=$2 2>/dev/null | hexdump -v -e '1/1 "%02x"'; echo; }
pw(){ printf "$2" | dd of=/proc/$P/mem bs=4 seek=$(($1/4)) conv=notrunc 2>/dev/null; }
rpc(){ pw $((MB+4)) "$2"; pw $MB "$1"; i=0; while [ $i -lt 400 ]; do [ "$(pk $MB 4)" = 00000000 ] && return 0; usleep 10000; i=$((i+1)); done; pw $MB '\x00\x00\x00\x00'; return 1; }
# чекаємо, доки інтерфейс повністю запуститься (ui_initial != 0)
i=0; while [ $i -lt 90 ]; do [ "$(pk 7732508 4)" != 00000000 ] && break; sleep 1; i=$((i+1)); done
sleep 4
[ "$(pidof tk_ui)" = "$P" ] || exit 0
H=$(pk 4267840 4); C=$(pk 11086720 108)
if [ "$H" = 4c28110c ] && [ "$C" = 000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000 ]; then
  pw 11086720 '\xa9\x00\x08\x3c\x00\x2b\x09\x8d\x16\x00\x20\x11\x00\x00\x00\x00\xd8\xff\xbd\x27\x24\x00\xbf\xaf\x04\x2b\x04\x8d\x08\x2b\x05\x8d\x0c\x2b\x06\x8d\x10\x2b\x07\x8d\x1c\x2b\x0a\x8d\x10\x00\xaa\xaf\x20\x2b\x0a\x8d\x14\x00\xaa\xaf\x25\xc8\x20\x01\x09\xf8\x20\x03\x00\x00\x00\x00\xa9\x00\x08\x3c\x14\x2b\x02\xad\x00\x2b\x00\xad\x18\x2b\x0a\x8d\x01\x00\x4a\x25\x18\x2b\x0a\xad\x24\x00\xbf\x8f\x28\x00\xbd\x27\x4c\x28\x11\x08\x00\x00\x00\x00'
  [ "$(pk 11086720 108)" = a900083c002b098d1600201100000000d8ffbd272400bfaf042b048d082b058d0c2b068d102b078d1c2b0a8d1000aaaf202b0a8d1400aaaf25c8200109f8200300000000a900083c142b02ad002b00ad182b0a8d01004a25182b0aad2400bf8f2800bd274c28110800000000 ] || exit 1
  pw 4267840 '\xe0\x4a\x2a\x0c'
elif [ "$H" != e04a2a0c ]; then exit 1; fi
wifi=0; zoom=0; pip=0; rect=0
. $ST
[ "$wifi" = 1 ] && [ -z "$(pidof hostapd)" ] && { rpc '\xc4\x3d\x41\x00' '\x0a\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00'; rpc '\xc4\x88\x41\x00' '\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00'; }
[ "$zoom" = 1 ] && { rpc '\x20\x8a\x42\x00' '\xe0\x2a\xa9\x00\xe4\x2a\xa9\x00\x00\x00\x00\x00\x00\x00\x00\x00'; rpc '\x00\x58\x41\x00' '\x13\x00\x00\x00\x01\x00\x00\x00\xe0\x2a\xa9\x00\x08\x00\x00\x00'; rpc '\xd4\x92\x41\x00' '\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00'; }
[ "$zoom" = 2 ] && { rpc '\x20\x8a\x42\x00' '\xe0\x2a\xa9\x00\xe4\x2a\xa9\x00\x00\x00\x00\x00\x00\x00\x00\x00'; rpc '\x00\x58\x41\x00' '\x13\x00\x00\x00\x02\x00\x00\x00\xe0\x2a\xa9\x00\x08\x00\x00\x00'; rpc '\xd4\x92\x41\x00' '\x02\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00'; }
[ "$pip" = 1 ] && { pw 11082008 '\x01\x00\x00\x00'; rpc '\xc4\x3d\x41\x00' '\x21\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00'; }
if [ "$rect" = 1 ]; then CV=$(pk 7732428 4); [ "$CV" != 00000000 ] && rpc '\x20\x9d\x44\x00' "$(echo $CV | sed 's/../\\x&/g')\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"; fi
exit 0
"""#

// MARK: - Кодування для оболонки приладу

func esc(_ bytes: [UInt8]) -> String {
    var s = ""
    s.reserveCapacity(bytes.count * 4)
    for b in bytes { s += String(format: "\\x%02x", b) }
    return s
}

func le32(_ v: Int) -> [UInt8] {
    let u = UInt32(truncatingIfNeeded: v)
    return [UInt8(u & 0xFF), UInt8((u >> 8) & 0xFF), UInt8((u >> 16) & 0xFF), UInt8((u >> 24) & 0xFF)]
}

func w32(_ vals: Int...) -> String {
    return esc(vals.flatMap { le32($0) })
}

/// Рядок оболонки, що викликає функцію tk_ui через «поштову скриньку» (до 4 аргументів).
func rpc(_ fn: Int, _ args: Int...) -> String {
    var a = args
    while a.count < 4 { a.append(0) }
    return "rpc '\(esc(le32(fn)))' '\(esc(a.flatMap { le32($0) }))'"
}

func pw(_ addr: Int, _ bytes: [UInt8]) -> String {
    return "pw \(addr) '\(esc(bytes))'"
}

func hexBytes(_ s: String) -> [UInt8]? {
    let c = Array(s.utf8)
    guard c.count % 2 == 0 else { return nil }
    var out = [UInt8]()
    out.reserveCapacity(c.count / 2)
    func nib(_ x: UInt8) -> UInt8? {
        switch x {
        case 48...57: return x - 48
        case 97...102: return x - 87
        case 65...70: return x - 55
        default: return nil
        }
    }
    var i = 0
    while i < c.count {
        guard let hi = nib(c[i]), let lo = nib(c[i + 1]) else { return nil }
        out.append(hi << 4 | lo)
        i += 2
    }
    return out
}

func u32(_ b: [UInt8], _ off: Int = 0) -> Int {
    return Int(b[off]) | Int(b[off + 1]) << 8 | Int(b[off + 2]) << 16 | Int(b[off + 3]) << 24
}
