package Network

import "core:fmt"
import "core:sync"
import enet "vendor:ENet"


// ================================================
// Server Configuration
// ================================================

Server_Config :: struct {

    // Server settings (require restart).
    port:                  u16,
    peer_capacity:         uint,
    compression:           bool,

    // Connection settings.
    max_clients:           uint,
    max_channels:          uint,

    // Bandwidth settings (bytes per second).
    incoming_bandwidth:    u32,
    outgoing_bandwidth:    u32,

    // Network loop settings (milliseconds).
    service_timeout_ms:    u32,

    // Connection health settings.
    ping_interval_ms:      u32,
    timeout_limit:         u32,
    timeout_min_ms:        u32,
    timeout_max_ms:        u32,

    // Debug settings.
    log_connections:       bool,
    log_packets:           bool,
    send_greeting:         bool,
}


// ================================================
// Default Server Configuration
// ================================================

DEFAULT_CONFIG :: Server_Config {

    // Server settings.
    port                  = 7777,
    peer_capacity         = 128,
    compression           = false,

    // Connection settings.
    max_clients           = 64,
    max_channels          = 1,

    // Bandwidth settings (0 = unlimited).
    incoming_bandwidth    = 0,
    outgoing_bandwidth    = 0,

    // Network loop settings.
    service_timeout_ms    = 2,

    // Connection health settings.
    ping_interval_ms      = 500,
    timeout_limit         = 32,
    timeout_min_ms        = 5_000,
    timeout_max_ms        = 30_000,

    // Debug settings.
    log_connections       = true,
    log_packets           = false,
    send_greeting         = true,
}


// ================================================
// Network State
// ================================================

Network_State :: struct {

    stop:         bool,
    listening:    bool,

    config_mutex: sync.Mutex,
    config:       Server_Config,
}


// ================================================
// Start Network
// ================================================

StartNetwork :: proc(net: ^Network_State) {

    // Load configuration.
    sync.mutex_lock(&net.config_mutex)

    if net.config == {} {
        net.config = DEFAULT_CONFIG
    }

    cfg := net.config

    sync.mutex_unlock(&net.config_mutex)


    // Validate peer capacity.
    if cfg.peer_capacity == 0 ||
       cfg.peer_capacity > enet.PROTOCOL_MAXIMUM_PEER_ID {

        fmt.println("Invalid ENet peer capacity")
        return
    }


    // Initialize ENet.
    if enet.initialize() != 0 {
        fmt.println("ENet initialization failed")
        return
    }
    defer enet.deinitialize()


    // Configure server address.
    address := enet.Address{
        host = enet.HOST_ANY,
        port = cfg.port,
    }


    // Create server host.
    server := enet.host_create(
        &address,
        cfg.peer_capacity,
        cfg.max_channels,
        cfg.incoming_bandwidth,
        cfg.outgoing_bandwidth,
    )

    if server == nil {
        fmt.println("Failed to create server on port", cfg.port)
        return
    }
    defer enet.host_destroy(server)


    // Enable packet compression.
    if cfg.compression {

        if enet.host_compress_with_range_coder(server) != 0 {
            fmt.println("Failed to enable ENet compression")
            return
        }
    }


    // Server is ready.
    sync.atomic_store(&net.listening, true)
    defer sync.atomic_store(&net.listening, false)

    fmt.println("Server listening on port", server.address.port)


    // ================================================
    // Network Event Loop
    // ================================================

    event: enet.Event

    for !sync.atomic_load(&net.stop) {


        // ================================================
        // Runtime Configuration Updates
        // ================================================

        if sync.mutex_try_lock(&net.config_mutex) {

            next := net.config

            sync.mutex_unlock(&net.config_mutex)

            // Apply configuration only when changed.
            if next != cfg {

                cfg = next

                // Update channel limit for future connections.
                enet.host_channel_limit(
                    server,
                    cfg.max_channels,
                )

                // Update bandwidth limits.
                enet.host_bandwidth_limit(
                    server,
                    cfg.incoming_bandwidth,
                    cfg.outgoing_bandwidth,
                )

                // Update all currently connected peers.
                for &peer in server.peers[:server.peerCount] {

                    if peer.state != .CONNECTED do continue

                    enet.peer_ping_interval(
                        &peer,
                        cfg.ping_interval_ms,
                    )

                    enet.peer_timeout(
                        &peer,
                        cfg.timeout_limit,
                        cfg.timeout_min_ms,
                        cfg.timeout_max_ms,
                    )
                }
            }
        }


        // ================================================
        // Process Network Events
        // ================================================

        status := enet.host_service(
            server,
            &event,
            cfg.service_timeout_ms,
        )

        if status < 0 {
            fmt.println("Network service failed")
            break
        }

        if status == 0 do continue


        switch event.type {


        // ================================================
        // Client Connected
        // ================================================

        case .CONNECT:

            // ENet has already counted this connection.
            if server.connectedPeers > cfg.max_clients {

                enet.peer_disconnect_now(event.peer, 1)
                continue
            }

            // Configure client ping interval.
            enet.peer_ping_interval(
                event.peer,
                cfg.ping_interval_ms,
            )

            // Configure client timeout.
            enet.peer_timeout(
                event.peer,
                cfg.timeout_limit,
                cfg.timeout_min_ms,
                cfg.timeout_max_ms,
            )

            if cfg.log_connections {
                fmt.println("Client connected!")
            }


            // Temporary connection test.
            if !cfg.send_greeting do continue

            message := "Hello from server!"

            packet := enet.packet_create(
                raw_data(message),
                uint(len(message)),
                {.RELIABLE},
            )

            if packet == nil {
                fmt.println("Failed to create packet")
                continue
            }

            if enet.peer_send(event.peer, 0, packet) != 0 {
                enet.packet_destroy(packet)
                fmt.println("Failed to send packet")
            }


        // ================================================
        // Packet Received
        // ================================================

        case .RECEIVE:

            packet := event.packet

            if cfg.log_packets {
                fmt.println("Received bytes:", packet.dataLength)
            }

            // Future packet processing goes here.

            enet.packet_destroy(packet)


        // ================================================
        // Client Disconnected
        // ================================================

        case .DISCONNECT:

            if cfg.log_connections {
                fmt.println("Client disconnected!")
            }


        case .NONE:
            continue
        }
    }

    fmt.println("Server network shutdown.")
}