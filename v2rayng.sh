
# ==========================================
# S4 - MIKROTIK GRE AUTO CONFIGURATION
# RouterOS 7.13.1
# Script owner: admin
# ==========================================

# IDENTITY
/system identity
set name=s4

# ==========================================
# GRE INTERFACE
# ==========================================

# Resolve GRE endpoint from DNS before creating the tunnel.
:local greHost "gre4.masterboot.net"
:local greRemoteIP ""

:do {
    :set greRemoteIP [:resolve domain-name=$greHost]
} on-error={
    :log error ("GRE-DNS: Initial DNS resolution failed for " . $greHost)
}

:if ([:len $greRemoteIP] > 0) do={

    /interface gre
    add name=gre-kharej mtu=1400 !keepalive remote-address=$greRemoteIP

    /ip address
    add address=10.10.30.1/30 interface=gre-kharej network=10.10.30.0

    /ip route
    add dst-address=10.10.30.2/32 gateway=gre-kharej

    :log info ("GRE-DNS: Initial GRE remote-address set to " . $greRemoteIP)

} else={

    :log error "GRE-DNS: GRE interface was not created because DNS resolution failed"

}

# ==========================================
# NAT
# ==========================================

/ip firewall nat
add chain=dstnat action=dst-nat comment="GRE-DNAT-443" \
    dst-address-type=local protocol=tcp dst-port=443 \
    to-addresses=10.10.30.2 to-ports=443

add chain=srcnat action=src-nat comment="GRE-SNAT-443" \
    dst-address=10.10.30.2 protocol=tcp dst-port=443 \
    to-addresses=10.10.30.1

add chain=dstnat action=dst-nat comment="GRE-DNAT-2083" \
    dst-address-type=local protocol=tcp dst-port=2083 \
    to-addresses=10.10.30.2 to-ports=2083

add chain=srcnat action=src-nat comment="GRE-SNAT-2083" \
    dst-address=10.10.30.2 protocol=tcp dst-port=2083 \
    to-addresses=10.10.30.1
# ==========================================
# Services
# ==========================================
/ip service
set telnet disabled=yes
set ftp disabled=yes
set www disabled=yes
set ssh disabled=yes
set api disabled=yes
set api-ssl disabled=yes

# ==========================================
# SSH PRIVATE KEY INSTALLATION
# USER: admin
# ==========================================

:local keyName "s4_gre_rsa"

:if ([:len [/file find where name=$keyName]] = 0) do={
    /file add name=$keyName
}

/file set [find where name=$keyName] contents="-----BEGIN RSA PRIVATE KEY-----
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
-----END RSA PRIVATE KEY-----"

/user/ssh-keys/private/import user=admin private-key-file=$keyName

/file remove [find where name=$keyName]

:log info "GRE-SYNC: SSH private key imported for admin"

# ==========================================
# REMOVE OLD SCRIPTS AND SCHEDULERS
# ==========================================

/system scheduler
remove [find where name="ubuntu-gre-sync-every-one-minutes"]
remove [find where name="ubuntu-gre-sync-every-five-minutes"]
remove [find where name="gre-dns-update-every-minute"]

/system script
remove [find where name="ubuntu-gre-sync"]
remove [find where name="update-gre-dns"]

# ==========================================
# SCRIPT 1: GRE DNS AUTO UPDATE
# OWNER: admin
# ==========================================

/system script
add name=update-gre-dns \
    owner=admin \
    dont-require-permissions=no \
    policy=read,write,test \
    source={

    :local host "gre4.masterboot.net"
    :local resolved ""
    :local current ""
    :local gre ""

    :do {
        :set resolved [:resolve domain-name=$host]
    } on-error={
        :log warning ("GRE-DNS: DNS resolution failed for " . $host)
    }

    :if ([:len $resolved] = 0) do={
        :log warning "GRE-DNS: Resolved IP is empty; existing GRE configuration was left unchanged"
        :return
    }

    :set gre [/interface gre find where name="gre-kharej"]

    :if ([:len $gre] = 0) do={

        /interface gre
        add name=gre-kharej mtu=1400 !keepalive remote-address=$resolved

        :set gre [/interface gre find where name="gre-kharej"]

        :log warning ("GRE-DNS: GRE interface was missing and has now been created with " . $resolved)

    } else={

        :set current [/interface gre get $gre remote-address]

        :if ($resolved != $current) do={

            /interface gre set $gre remote-address=$resolved

            :log info ("GRE-DNS: Remote IP changed from " . $current . " to " . $resolved)

        } else={

            :log info ("GRE-DNS: Remote IP unchanged: " . $current)

        }

    }

    :if ([:len [/ip address find where address="10.10.30.1/30" and interface="gre-kharej"]] = 0) do={
        /ip address add address=10.10.30.1/30 interface=gre-kharej network=10.10.30.0
        :log info "GRE-DNS: GRE tunnel IP address added"
    }

    :if ([:len [/ip route find where dst-address="10.10.30.2/32" and gateway="gre-kharej"]] = 0) do={
        /ip route add dst-address=10.10.30.2/32 gateway=gre-kharej
        :log info "GRE-DNS: GRE host route added"
    }

}

# ==========================================
# SCRIPT 2: UBUNTU GRE REMOTE IP SYNC
# OWNER: admin
# Ubuntu detects MikroTik source IP from SSH_CONNECTION.
# No ipify request and no IP argument is sent.
# ==========================================

/system script
add name=ubuntu-gre-sync \
    owner=admin \
    dont-require-permissions=no \
    policy=read,write,test,ftp \
    source={

    :global ubuntuRebootAttempted

    :if ([:typeof $ubuntuRebootAttempted] = "nothing") do={
        :set ubuntuRebootAttempted false
    }

    :local ubuntuIP ""
    :local sshHost "gre4.masterboot.net"
    :local sshResult ""
    :local remoteCommand "/usr/local/sbin/update-gre-remote"
    :local exitCode ""
    :local output ""

    # --------------------------------------
    # STEP 1: RESOLVE UBUNTU SERVER
    # --------------------------------------

    :do {
        :set ubuntuIP [:resolve domain-name=$sshHost]
    } on-error={
        :log error ("GRE-SYNC: Ubuntu DNS resolution failed: " . $sshHost)
        :return
    }

    :if ([:len $ubuntuIP] = 0) do={
        :log error "GRE-SYNC: Ubuntu IP is empty"
        :return
    }

    :log info ("GRE-SYNC: Ubuntu server IP: " . $ubuntuIP)

    # --------------------------------------
    # STEP 2: SSH EXECUTION
    # Ubuntu updater reads SSH_CONNECTION itself.
    # SSH_CONNECTION = CLIENT_IP CLIENT_PORT SERVER_IP SERVER_PORT
    # --------------------------------------

    :do {
        :set sshResult [/system ssh-exec address=$ubuntuIP user=root command=$remoteCommand as-value]
    } on-error={
        :log error "GRE-SYNC: SSH connection or authentication failed"
        :return
    }

    # --------------------------------------
    # STEP 3: CHECK SSH RESULT
    # --------------------------------------

    :set exitCode ($sshResult->"exit-code")
    :set output ($sshResult->"output")

    :if ([:typeof $exitCode] = "nothing") do={
        :log error ("GRE-SYNC: SSH returned no exit code. Output: " . $output)
        :return
    }

    :if ($exitCode != 0) do={
        :log error ("GRE-SYNC: Ubuntu updater failed. Exit code: " . $exitCode . " Output: " . $output)
        :return
    }

    :log info ("GRE-SYNC: Ubuntu source-IP updater completed: " . $output)

    # --------------------------------------
    # STEP 4: WAIT FOR GRE CONFIGURATION
    # --------------------------------------

    :log info "GRE-SYNC: Waiting 5 seconds for GRE"
    :delay 5s

    # --------------------------------------
    # STEP 5: PING UBUNTU GRE ADDRESS
    # --------------------------------------

    :local pingReceived 0
    :set pingReceived [/ping address=10.10.30.2 count=5 interval=1s]

    :log info ("GRE-SYNC: Ping received: " . $pingReceived . "/5")

    # --------------------------------------
    # STEP 6: CHECK GRE CONNECTIVITY
    # --------------------------------------

    :if ($pingReceived > 0) do={

        :set ubuntuRebootAttempted false
        :log info "GRE-SYNC: GRE CONNECTED - NO REBOOT REQUIRED"

    } else={

        :log warning "GRE-SYNC: GRE PING TIMEOUT"

        # ----------------------------------
        # STEP 7: REBOOT UBUNTU ONLY ONCE
        # ----------------------------------

        :if ($ubuntuRebootAttempted = false) do={

            :set ubuntuRebootAttempted true
            :log warning "GRE-SYNC: Sending Ubuntu reboot command"

            :do {
                /system ssh-exec address=$ubuntuIP user=root command="/usr/bin/nohup /sbin/reboot >/dev/null 2>&1 &"
                :log warning "GRE-SYNC: Ubuntu reboot command sent"
            } on-error={
                :log error "GRE-SYNC: Failed to send Ubuntu reboot command"
            }

        } else={
            :log warning "GRE-SYNC: Reboot already attempted - skipping"
        }

    }
}

# ==========================================
# SCHEDULER 1: GRE DNS UPDATE
# EVERY 1 MINUTE
# ==========================================

/system scheduler
add name=gre-dns-update-every-minute \
    start-time=startup \
    interval=1m \
    on-event="/system script run update-gre-dns" \
    policy=read,write,test

# ==========================================
# SCHEDULER 2: UBUNTU IP SYNC
# EVERY 1 MINUTE
# ==========================================

/system scheduler
add name=ubuntu-gre-sync-every-one-minutes \
    start-time=startup \
    interval=1m \
    on-event="/system script run ubuntu-gre-sync" \
    policy=read,write,test,ftp

# ==========================================
# FINISH
# ==========================================

:log info "S4: GRE configuration completed"
:log info "S4: SSH key assigned to admin"
:log info "S4: DNS updater scheduler installed"
:log info "S4: Ubuntu GRE sync scheduler installed"
