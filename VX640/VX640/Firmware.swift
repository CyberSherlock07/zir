import Foundation

// Згенеровано з VX640_Desktop.py — адреси для tk_ui розміром 1810988 байт (збірка scope_ui_41).
// Не редагуйте вручну: значення мають збігатися з десктопною версією.

struct Param {
    let off: Int
    let cmd: Int
    let key: Int
    let max: Int
    let keyName: String
}

enum FW {
    static let hosts = ["192.168.1.19", "169.254.1.1"]
    static let shellPort: UInt16 = 8643
    static let tkSize = 1810988
    static let cave = 0x44CC00
    static let hook = 0x4120E0
    static let hookOrig: UInt32 = 0xC113094
    static let hookJal: UInt32 = 0xC113300
    static let mb = 0xA95FC0
    static let scr = 0xA95FA0
    static let cfg = 0xA95BB0
    static let gZoom = 0x763308
    static let gPip = 0xA94DE8
    static let gRec = 0x7630F0
    static let gUiInitial = 0x76310C
    static let gCanvas = 0x7630BC
    static let lvObjFlagsOff = 0x1C

    static let fSendCmdOp = 0x413F78
    static let fSendCmdOpExt = 0x415A0C
    static let fModifyInt = 0x40FF18
    static let fUpdatePalette = 0x41931C
    static let fUpdateZoom = 0x4194F4
    static let fGetCurPos = 0x429B70
    static let fSetWifiHide = 0x418AE4
    static let fConfigSys = 0x410534
    static let fObjAddFlag = 0x44BE40
    static let fObjClearFlag = 0x44BA70

    static let paramOrder = ["ir_pellate", "oled_brightness", "ir_brightness", "ir_contrast", "ir_dde"]
    static let params: [String: Param] = [
        "ir_pellate": Param(off: 0x30, cmd: 0x11, key: 0x4458FC, max: 3, keyName: "ir_pellate"),
        "oled_brightness": Param(off: 0x34, cmd: 0xB, key: 0x445C28, max: 9, keyName: "oled_brightness"),
        "ir_brightness": Param(off: 0x38, cmd: 0xF, key: 0x4459DC, max: 9, keyName: "ir_brightness"),
        "ir_contrast": Param(off: 0x3C, cmd: 0x10, key: 0x445A60, max: 9, keyName: "ir_contrast"),
        "ir_dde": Param(off: 0x40, cmd: 0xE, key: 0x445974, max: 9, keyName: "ir_dde")
    ]

    /// Код «поштової скриньки» (MIPS, little-endian), який записується у вільне місце tk_ui.
    static let caveHex = "a900083cc05f098d1600201100000000d8ffbd272400bfafc45f048dc85f058dcc5f068dd05f078ddc5f0a8d1000aaafe05f0a8d1400aaaf25c8200109f8200300000000a900083cd45f02adc05f00add85f0a8d01004a25d85f0aad2400bf8f2800bd279430110800000000"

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

    /// Скрипт для приладу: після ввімкнення сам ставить канал керування й відновлює WiFi/zoom/PIP/маску.
    static let bootScript = #"""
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
}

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
