import Foundation
import Darwin

/// Bridge virtuale PERMANENTE (v4.12): `feth0` ⇄ `feth1` (coppia di interfacce virtuali) + `bridge1` con i due membri e
/// due indirizzi Art-Net statici (2.0.0.1 e 10.0.0.1, netmask 255.0.0.0), mantenuti da un `LaunchDaemon` che li ricrea
/// all'avvio, al risveglio dallo standby e ogni 20 secondi se qualcosa sparisce.
///
/// Tutto passa da `NSAppleScript` con `do shell script … with administrator privileges`: il prompt nativo di macOS
/// (password o Touch ID) compare da solo. Lo script di sistema viaggia codificato in base64 dentro il comando: nessun
/// file temporaneo modificabile da altri processi tra la scrittura e l'esecuzione con privilegi.
enum PermanentBridgeTool {
    static let label = "com.artnetstage.bridge1"
    static let plistPath = "/Library/LaunchDaemons/com.artnetstage.bridge1.plist"
    static let scriptPath = "/usr/local/libexec/artnetstage-bridge1.sh"
    /// Presente solo se `bridge1` è stato creato da noi: alla disattivazione allora lo distruggiamo.
    static let markerPath = "/usr/local/libexec/artnetstage-bridge1.created"
    static let addresses: [(ip: String, mask: String)] = [("2.0.0.1", "255.0.0.0"), ("10.0.0.1", "255.0.0.0")]

    // MARK: Stato in tempo reale

    struct Status: Equatable {
        var feth0 = false
        var feth1 = false
        var bridge1 = false
        var daemonInstalled = false
        /// Le tre interfacce esistono nel sistema.
        var active: Bool { feth0 && feth1 && bridge1 }
        /// Attivo E mantenuto da un LaunchDaemon (sopravvive a riavvio e standby).
        var permanent: Bool { active && daemonInstalled }
    }

    /// Letture leggere (`if_nametoindex`, esistenza del file): si possono ripetere a ogni pochi secondi.
    static func currentStatus() -> Status {
        Status(feth0: BridgeTool.exists("feth0"),
               feth1: BridgeTool.exists("feth1"),
               bridge1: BridgeTool.exists("bridge1"),
               daemonInstalled: FileManager.default.fileExists(atPath: plistPath))
    }

    // MARK: Script di sistema

    /// Idempotente: crea solo ciò che manca. È lo script che esegue anche il LaunchDaemon.
    static var ensureScript: String {
        var s = """
        #!/bin/sh
        # ArtNet Stage 4.12 — bridge virtuale permanente (feth0 / feth1 / bridge1). Idempotente.
        IFC=/sbin/ifconfig
        MARK=\(markerPath)
        $IFC feth0 >/dev/null 2>&1 || $IFC feth0 create
        $IFC feth1 >/dev/null 2>&1 || $IFC feth1 create
        $IFC feth0 2>/dev/null | grep -q 'peer: feth1' || $IFC feth0 peer feth1 >/dev/null 2>&1
        if ! $IFC bridge1 >/dev/null 2>&1; then
            $IFC bridge1 create && /usr/bin/touch "$MARK"
        fi
        $IFC bridge1 2>/dev/null | grep -q 'member: feth0 ' || $IFC bridge1 addm feth0
        $IFC bridge1 2>/dev/null | grep -q 'member: feth1 ' || $IFC bridge1 addm feth1
        # feth0 e feth1 sono i due capi dello stesso cavo virtuale: con entrambi nel bridge si formerebbe un anello.
        # Porte «private» (niente inoltro tra loro) oppure, se non supportato, spanning tree.
        $IFC bridge1 private feth0 >/dev/null 2>&1 || $IFC bridge1 stp feth0 >/dev/null 2>&1
        $IFC bridge1 private feth1 >/dev/null 2>&1 || $IFC bridge1 stp feth1 >/dev/null 2>&1
        $IFC feth0 up
        $IFC feth1 up

        """
        for a in addresses {
            s += "$IFC bridge1 2>/dev/null | grep -q 'inet \(a.ip) ' || $IFC bridge1 inet \(a.ip) netmask \(a.mask) alias\n"
        }
        s += "$IFC bridge1 up\nexit 0\n"
        return s
    }

    static var daemonPlist: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>/bin/sh</string>
                <string>\(scriptPath)</string>
            </array>
            <key>RunAtLoad</key><true/>
            <key>StartInterval</key><integer>20</integer>
            <key>StandardErrorPath</key><string>/var/log/artnetstage-bridge1.log</string>
            <key>StandardOutPath</key><string>/var/log/artnetstage-bridge1.log</string>
        </dict>
        </plist>

        """
    }

    /// Installa lo script e il LaunchDaemon, li carica e applica subito la configurazione.
    static var installScript: String {
        """
        #!/bin/sh
        /bin/mkdir -p /usr/local/libexec || exit 1
        /bin/cat > \(scriptPath) <<'ANS_BRIDGE_SCRIPT'
        \(ensureScript)ANS_BRIDGE_SCRIPT
        /usr/sbin/chown root:wheel \(scriptPath)
        /bin/chmod 755 \(scriptPath)
        /bin/cat > \(plistPath) <<'ANS_BRIDGE_PLIST'
        \(daemonPlist)ANS_BRIDGE_PLIST
        /usr/sbin/chown root:wheel \(plistPath)
        /bin/chmod 644 \(plistPath)
        /bin/launchctl bootout system/\(label) >/dev/null 2>&1
        BOOT_OK=1
        /bin/launchctl bootstrap system \(plistPath) >/dev/null 2>&1 || BOOT_OK=0
        /bin/launchctl enable system/\(label) >/dev/null 2>&1
        /bin/sh \(scriptPath)
        if ! /sbin/ifconfig bridge1 >/dev/null 2>&1 || ! /sbin/ifconfig feth0 >/dev/null 2>&1 || ! /sbin/ifconfig feth1 >/dev/null 2>&1; then
            echo "bridge1 / feth0 / feth1 non risultano creati" >&2
            exit 1
        fi
        if [ "$BOOT_OK" = "0" ]; then
            echo "Interfacce create, ma launchctl non ha caricato il LaunchDaemon: sarà attivo dal prossimo riavvio del Mac." >&2
            exit 1
        fi
        exit 0

        """
    }

    /// Scarica il LaunchDaemon, toglie i file e distrugge bridge1 (se creato da noi o rimasto senza membri), feth0 e feth1.
    static var uninstallScript: String {
        var s = """
        #!/bin/sh
        IFC=/sbin/ifconfig
        /bin/launchctl bootout system/\(label) >/dev/null 2>&1
        /bin/rm -f \(plistPath) \(scriptPath)

        """
        for a in addresses { s += "$IFC bridge1 -alias \(a.ip) >/dev/null 2>&1\n" }
        s += """
        $IFC bridge1 deletem feth0 >/dev/null 2>&1
        $IFC bridge1 deletem feth1 >/dev/null 2>&1
        if [ -f \(markerPath) ] || ! $IFC bridge1 2>/dev/null | grep -q 'member:'; then
            $IFC bridge1 destroy >/dev/null 2>&1
        fi
        /bin/rm -f \(markerPath)
        $IFC feth0 destroy >/dev/null 2>&1
        $IFC feth1 destroy >/dev/null 2>&1
        exit 0

        """
        return s
    }

    // MARK: Esecuzione con privilegi

    /// Va chiamata dal thread principale (come `BridgeTool.activate`): il prompt di sistema compare da solo.
    static func install(completion: @escaping (BridgeTool.Outcome) -> Void) {
        runPrivileged(installScript, completion: completion)
    }

    static func uninstall(completion: @escaping (BridgeTool.Outcome) -> Void) {
        runPrivileged(uninstallScript, completion: completion)
    }

    private static func runPrivileged(_ shell: String, completion: @escaping (BridgeTool.Outcome) -> Void) {
        let payload = Data(shell.utf8).base64EncodedString()
        // File temporaneo creato da root in /tmp (0600, nome casuale), eseguito e cancellato subito.
        let command = "T=$(/usr/bin/mktemp /tmp/artnetstage.XXXXXX) && echo '\(payload)' | /usr/bin/base64 -D > \"$T\" && /bin/sh \"$T\"; RC=$?; /bin/rm -f \"$T\"; exit $RC"
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        guard let script = NSAppleScript(source: source) else {
            completion(.failure("Impossibile preparare lo script di sistema."))
            return
        }
        var errorInfo: NSDictionary?
        script.executeAndReturnError(&errorInfo)
        if let info = errorInfo {
            let number = (info["NSAppleScriptErrorNumber"] as? Int) ?? 0
            let raw = (info["NSAppleScriptErrorMessage"] as? String) ?? ""
            if number == -128 {
                completion(.failure("Operazione annullata: password non inserita."))
            } else {
                completion(.failure(raw.isEmpty ? "Operazione non riuscita (codice \(number))." : raw))
            }
        } else {
            completion(.success)
        }
    }
}
