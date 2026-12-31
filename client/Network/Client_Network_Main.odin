package Network

import "core:fmt"
import "core:sync"
import enet "vendor:ENet"


// ================================================
// Client Configuration
// ================================================

// Connection settings.
SERVER_IP              :: cstring("127.0.0.1")
SERVER_PORT            :: u16(7777)
CHANNELS               :: uint(1)
CONNECT_DATA           :: u32(0)
COMPRESSION            :: bool(false)

// Bandwidth settings (bytes per second, 0 = unlimited).
INCOMING_BANDWIDTH     :: u32(0)
OUTGOING_BANDWIDTH     :: u32(0)

// Network loop settings (milliseconds).
SERVICE_TIMEOUT_MS     :: u32(2)

// Connection health settings.
PING_INTERVAL_MS       :: u32(500)
TIMEOUT_LIMIT          :: u32(32)
TIMEOUT_MIN_MS         :: u32(5_000)
TIMEOUT_MAX_MS         :: u32(30_000)


// ================================================
// Compile-Time Validation
// ================================================

#assert(CHANNELS >= 1 && CHANNELS <= enet.PROTOCOL_MAXIMUM_CHANNEL_COUNT)
#assert(TIMEOUT_MIN_MS <= TIMEOUT_MAX_MS)


// ================================================
// Network State
// ================================================

Network_State :: struct {
    stop:      bool,
    connected: bool,
}


// ================================================
// Start Network
// ================================================

StartNetwork :: proc(net: ^Network_State) {

    sync.atomic_store(&net.connected, false)

    fmt.println("[Network] Starting client")
    defer fmt.println("[Network] Client stopped")


    // Initialize ENet.
    if enet.initialize() != 0 {
        fmt.println("[Network] ENet initialization failed")
        return
    }
    defer enet.deinitialize()

    fmt.println("[Network] ENet initialized")


    // Create client host.
    client := enet.host_create(
        nil,
        1,
        CHANNELS,
        INCOMING_BANDWIDTH,
        OUTGOING_BANDWIDTH,
    )

    if client == nil {
        fmt.println("[Network] Failed to create client host")
        return
    }
    defer enet.host_destroy(client)

    fmt.printf(
        "[Network] Host created, channels=%d, compression=%v\n",
        CHANNELS,
        COMPRESSION,
    )


    // Enable packet compression.
    when COMPRESSION {

        if enet.host_compress_with_range_coder(client) != 0 {
            fmt.println("[Network] Failed to enable compression")
            return
        }
    }


    // Configure server address.
    address := enet.Address{
        port = SERVER_PORT,
    }

    if enet.address_set_host_ip(&address, SERVER_IP) != 0 {
        fmt.println("[Network] Invalid server IP", SERVER_IP)
        return
    }


    // Connect to server.
    fmt.printf("[Network] Connecting to %s:%d\n", SERVER_IP, SERVER_PORT)

    peer := enet.host_connect(
        client,
        &address,
        CHANNELS,
        CONNECT_DATA,
    )

    if peer == nil {
        fmt.println("[Network] Failed to initiate connection")
        return
    }

    defer sync.atomic_store(&net.connected, false)


    // Configure ping interval.
    enet.peer_ping_interval(
        peer,
        PING_INTERVAL_MS,
    )


    // Configure connection timeout.
    enet.peer_timeout(
        peer,
        TIMEOUT_LIMIT,
        TIMEOUT_MIN_MS,
        TIMEOUT_MAX_MS,
    )


    // ================================================
    // Network Event Loop
    // ================================================

    event: enet.Event

    for !sync.atomic_load(&net.stop) {

        status := enet.host_service(
            client,
            &event,
            SERVICE_TIMEOUT_MS,
        )

        if status < 0 {
            fmt.println("[Network] Service failed", status)
            break
        }

        if status == 0 do continue


        switch event.type {


        // ================================================
        // Connected to Server
        // ================================================

        case .CONNECT:

            sync.atomic_store(&net.connected, true)

            fmt.printf(
                "[Network] Connected to %s:%d\n",
                SERVER_IP,
                SERVER_PORT,
            )


        // ================================================
        // Packet Received
        // ================================================

        case .RECEIVE:

            packet := event.packet
            defer enet.packet_destroy(packet)

            data := packet.data[:packet.dataLength]

            fmt.printf(
                "[Network] Received channel=%d bytes=%d data=%q\n",
                event.channelID,
                packet.dataLength,
                string(data),
            )

            // Future packet processing goes here.


        // ================================================
        // Disconnected from Server
        // ================================================

        case .DISCONNECT:

            fmt.printf(
                "[Network] Disconnected or timed out, data=%d\n",
                event.data,
            )

            return


        case .NONE:
            continue
        }
    }


    // ================================================
    // Network Shutdown
    // ================================================

    fmt.println("[Network] Disconnecting from server")

    enet.peer_disconnect_now(peer, 0)
}