# Understanding Flow Control Management in PCIe

Assume Device B has advertised space for eight Posted headers and 32 Posted data credits. Device A sends eight Memory Write TLPs, each carrying 64 bytes. A now has a ninth write ready. B has acknowledged the first eight TLPs. Can A send the ninth?

An ACK alone cannot answer that question. It tells A which TLPs B received successfully. A also needs to know whether B has made enough receive space available again. That information comes back through an UpdateFC DLLP.

In our PCIe Gen1/Gen2 design, Flow Control Initialization establishes the starting limits for Virtual Channel 0 (VC0). This reference follows what happens next, from checking a new TLP through returning receive space and applying an updated limit. We use the module names and signal names from the combined `design.sv` implementation.

## 1. What do we need to track?

Consider one direction of traffic, from A to B. The TLP travels from A to B. The advertisement describing B’s receive space travels from B to A.

For each finite credit field, three values explain the entire process.

| Value | Maintained by | Meaning |
|---|---|---|
| Allocated | B’s receiver | Initial credits plus all credits B has made available again. |
| Limit | A’s transmitter | Latest cumulative allocation A has learned from B. |
| Consumed | A’s transmitter | Credits A has used for accepted new TLPs since initialization. |

A calculates the available credits by subtracting consumed from limit using the field’s counter width. B’s allocation can be ahead of A’s limit while an update is waiting to be transmitted or has been lost.

Suppose B initially offers four header credits. A sends two TLPs and has two credits left. B then frees both header slots and advertises six. A’s new available count is 6 − 2 = 4. B still has the same four physical slots. The value six records how many header credits B has granted over time.

**UpdateFC carries a cumulative limit.** The transmitter replaces its previous limit with the received value. Adding six to the old limit would grant space that B never offered.

## 2. Which modules participate?

| Module | Role after initialization |
|---|---|
| `pcie_rx_fc_update` | Loads the peer’s initial limits and processes incoming UpdateFC DLLPs. |
| `pcie_tx_fc_check` | Checks whether the pending TLP fits within the peer’s advertised limits. |
| `pcie_tx_credit_mgr` | Records credits consumed when a new TLP is accepted. |
| `pcie_tx_flow_ctrl` | Connects those three blocks and generates the TLP handshake. |
| `pcie_rx_credit_mgr` | Tracks local receive capacity made available again. |
| `pcie_fc_update_ctrl` | Captures the current allocations and schedules outgoing UpdateFC DLLPs. |
| `pcie_fc_tx_mux` | Selects the outgoing FC source and routes the ready signal back to it. |
| `pcie_rx_flow_ctrl` | Connects the local release interface, allocation counters and outgoing DLLP path. |
| `pcie_flow_ctrl` | Connects the RX and TX wrappers and shares the initialization results and incoming DLLPs. |

Why is `pcie_rx_fc_update` inside the TX wrapper? It receives a control packet from the peer, but the result determines what our transmitter may send. Similarly, our RX wrapper generates outgoing control packets because the remote transmitter needs information about our receiver.

## 3. Determine the credits required by a TLP

Our design tracks six independent fields. Posted, Non-Posted and Completion traffic each have a header field and a data field.

| `tlp_type` | Category | Header | Data | Example |
|---|---|---|---|---|
| `2'b00` | Posted | PH | PD | Memory Write |
| `2'b01` | Non-Posted | NPH | NPD | Memory Read request |
| `2'b10` | Completion | CplH | CplD | Completion with Data |

These two-bit values are local RTL encodings. The control logic upstream of the wrapper supplies the category and `tlp_data_credits`.

Each new TLP requires one header credit. Each data credit covers up to 16 bytes of carried payload. Divide the payload size by 16 and round up. A TLP carrying no payload requires zero data credits.

| TLP | Header requirement | Data requirement |
|---|---|---|
| Memory Write carrying 4 bytes | 1 PH | 1 PD |
| Memory Write carrying 20 bytes | 1 PH | 2 PD |
| Memory Write carrying 64 bytes | 1 PH | 4 PD |
| Memory Read requesting 64 bytes | 1 NPH | 0 NPD |
| Completion returning 64 bytes in one TLP | 1 CplH | 4 CplD |

The Memory Read illustrates why the actual payload matters. Its request specifies a length of 64 bytes but carries no returned data. The Completion carries those bytes in the opposite direction and uses that direction’s Completion credits.

One 64-byte write uses one sequence number, one header credit and four data credits. Four data credits do not divide the write into four TLPs.

## 4. Load and update the peer’s limits

The `pcie_rx_fc_update` module first loads the six values captured during initialization. Its load condition is

```verilog
wire load = fi1 && !credits_initialized;
```

Once `fi1` indicates that every category has been received, we capture the values once and assert `credits_initialized`. The separate `fc_init_done` condition still prevents new TLP admission until the full handshake finishes.

For example, the Posted header field is initialized using

```verilog
ph_limit    <= rx_fc_ph;
ph_infinite <= (rx_fc_ph == 0);
```

Why store a separate infinite flag?

A zero received during initialization denotes infinite credits for that field. A finite cumulative counter can also become zero later through rollover. If we tested `ph_limit == 0` on every cycle, a perfectly ordinary rollover could accidentally disable header checking.

The initial advertisement determines the infinite flag. Incoming updates change only finite limits and only for the selected category.

| Received VC0 DLLP | Type byte | Finite limits replaced |
|---|---|---|
| `UpdateFC_P` | 0x80 | `ph_limit`, `pd_limit` |
| `UpdateFC_NP` | 0x90 | `nph_limit`, `npd_limit` |
| `UpdateFC_Cpl` | 0xA0 | `cplh_limit`, `cpld_limit` |

The decoder must present a validated DLLP body on `rx_dllp` with `rx_dllp_valid` asserted. If an update arrives on the same edge as the initial load, the saved RTL gives the matching finite update fields priority. All other fields retain their initial values.

## 5. Check whether the pending TLP can be accepted

The `pcie_tx_fc_check` module asks whether enough header and data credits would remain if we accepted the pending TLP.

Assume we have two Posted header credits and three Posted data credits available. A 64-byte Memory Write requires one header and four data credits. The header check passes, but the data check fails. We hold the write until sufficient data credits become available.

The RTL performs the check using fixed-width subtraction. The Posted path is shown below.

```verilog
wire [7:0] ph_diff = ph_limit - (ph_consumed + 8'd1);
wire ph_ok = ph_infinite || (ph_diff <= 128);

wire [11:0] pd_diff = pd_limit - (pd_consumed + tlp_data_credits);
wire pd_ok = pd_infinite || (tlp_data_credits == 0) ||
             (pd_diff <= 2048);
```

The expression in parentheses includes the pending TLP. The subtraction therefore gives the balance that would remain after accepting it.

Assume `pd_limit = 32`, `pd_consumed = 29` and the pending packet requires four data credits. The mathematical result is 32 − 33 = −1. In a 12-bit field that becomes 4095. The comparison fails, so admission is blocked. If the packet needs only three credits, the result is zero and the check passes. We can use the last available credit.

Why compare against 128 and 2048?

The header counters wrap at 256 and the data counters at 4096. PCIe uses half of each counter range to distinguish a valid remaining balance from a wrapped shortfall within the legal credit window. The comparison thresholds are separate from the maximum finite initial advertisements of 127 and 2047.

For a rollover example, assume the header limit has wrapped to 2 while the consumed counter is 254. There are (2 − 254) mod 256 = 4 headers available. After accepting one additional header, the RTL calculates (2 − 255) mod 256 = 3. A direct comparison of 2 against 255 would incorrectly block the TLP.

The checker selects the pair corresponding to `tlp_type`. It asserts `tlp_allowed` only when the link is enabled, initialization is complete, the limits are loaded and both applicable checks pass. The unused category encoding is blocked.

## 6. Consume credits exactly once

The TX wrapper distinguishes permission from acceptance.

```verilog
assign tlp_tx_valid = rst_n && tlp_valid && tlp_allowed;
assign tlp_ready    = rst_n && tlp_allowed && tlp_tx_ready;
assign tlp_accepted = tlp_valid && tlp_ready;
```

Suppose a valid 64-byte write remains at the interface for five cycles because the downstream logic is busy. During those cycles, `tlp_allowed` can remain high. The counters must stay unchanged until `tlp_accepted` is sampled high.

On acceptance, `pcie_tx_credit_mgr` increments only the selected category. For a Posted TLP it performs

```verilog
ph_consumed <= ph_consumed + 1'b1;
pd_consumed <= pd_consumed + tlp_data_credits;
```

The counters start at zero and advance cumulatively. An ACK does not decrement them. An UpdateFC changes the corresponding limit. Retransmission reuses the original allocation, so the replay path must bypass this new-TLP accounting event.

The wrapper assumes one acceptance per complete new TLP. If a datapath carries one packet over several beats, integration logic must generate one admission event for that packet. Counting every beat would consume a header repeatedly.

## 7. Return space at the receiver

Once Device B has processed a received TLP far enough to reuse its buffer space, the local receive logic reports the released units to `pcie_rx_credit_mgr`.

For one 64-byte Memory Write whose header and payload storage become reusable together, the release interface carries

```verilog
release_valid = 1'b1;
release_type  = 2'b00;
release_hdr   = 8'd1;
release_data  = 12'd4;
```

The quantities are already expressed in credits. Sending 64 on `release_data` would advertise 1024 bytes of returned capacity.

The RX manager starts its cumulative allocation counters at the local advertised parameters. In the Posted branch, it adds the released amounts independently.

```verilog
if (!PH_INFINITE)
    rx_ph_allocated <= rx_ph_allocated + release_hdr;

if (!PD_INFINITE)
    rx_pd_allocated <= rx_pd_allocated + release_data;
```

With initial values of 8 and 32, one release moves the counters to 9 and 36. The receiver can report header and data space separately by supplying zero for whichever quantity has not yet been freed.

This interface has no `release_ready`. Every enabled rising edge with `release_valid` asserted records another release. The upstream logic must report each return once. If two categories release space together, the single-category input requires upstream buffering or serialization.

**Two different operations use the word release.** An ACK lets the sender remove acknowledged copies from its Replay Buffer. A receive-buffer release lets the receiver advertise reusable storage. The first event does not prove the second has happened.

## 8. Construct and schedule UpdateFC DLLPs

The `pcie_fc_update_ctrl` module observes all six local allocation counters. It starts a group when any counter changes or the periodic timer expires.

```verilog
wire enabled = dl_enable && fc_init_done;
wire expired = timer >= UPDATE_INTERVAL_CYCLES - 1;
wire start   = enabled && state == IDLE &&
               (expired || snapshot != current);
wire sent    = tx_dllp_valid && tx_dllp_ready;
```

The saved implementation initializes the timer to its terminal value. This requests the first group immediately after initialization. Each group start resets the timer. With the default 2500 cycles and a 250 MHz clock, the nominal interval between periodic group starts is 10 µs. A change can trigger an earlier group.

Why capture a snapshot?

Suppose we offer UpdateFC-P with values 9 and 36. While the downstream interface is stalled, another write releases space and the live values advance to 10 and 40. The offered DLLP must remain stable until accepted.

At group start, the controller stores all six fields in a 60-bit register. The three pairs each occupy 8 + 12 = 20 bits. The FSM builds the entire group from these stored values.

| State in the combined RTL | Action |
|---|---|
| `IDLE` | Wait for a change or timer expiry and capture the snapshot. |
| `P` | Offer UpdateFC-P using the saved PH and PD values. |
| `NP` | Offer UpdateFC-NP using the saved NPH and NPD values. |
| `CPL` | Offer UpdateFC-Cpl using the saved CplH and CplD values, then return to IDLE. |

Each sending state advances only on `sent`. When the controller returns to IDLE, it compares the live counters with the snapshot again. A release during a stalled group therefore triggers another group carrying the newer values.

Sending all three categories together is a choice in our RTL. If both fields of a category were advertised as infinite, that category requires no further updates. Our controller still sends its zero fields, which the peer ignores. If only one field is infinite, the finite field still needs updates.

The 10 µs setting is an implementation choice. The PCIe rules also cover low-credit events and periodic scheduling for finite credits. In L0 or L0s, the normal periodic limit is 30 µs with the specified −0%/+50% tolerance, or 120 µs with Extended Synch enabled. Check actual scheduling under arbitration and backpressure. A timer expiration alone cannot guarantee that the outgoing interface accepted a packet.

## 9. Route the outgoing update and apply it at the peer

Once `fc_init_done` is high, `pcie_fc_tx_mux` selects the update source while the Data Link Layer is enabled.

```verilog
tx_dllp           = update_dllp;
tx_dllp_valid     = update_dllp_valid;
update_dllp_ready = tx_dllp_ready;
```

The multiplexer forwards a 32-bit DLLP body. CRC-16 generation, framing and link transmission occur downstream. The ready signal acknowledges a local interface transfer. It cannot tell B that A has received the update.

At A, the decoder validates the incoming DLLP. The `pcie_rx_fc_update` module replaces the selected finite limits on the clock edge. The combinational checker then evaluates the waiting TLP against those new limits. The top-level wrapper connects the same logic in both devices so traffic can move independently in either direction.

## 10. Complete example — Why the ninth write waits

Return to our opening example. B advertises 8 PH and 32 PD. Each write uses 1 PH and 4 PD. Assume all other admission conditions are satisfied. If a four-entry Replay Buffer is present, earlier writes must be acknowledged along the way to make room for all eight.

Each pair below is shown as header credits followed by data credits.

| Event | B allocated | A limit | A consumed | A available |
|---|---|---|---|---|
| Initialization finishes | 8, 32 | 8, 32 | 0, 0 | 8, 32 |
| A accepts write 1 | 8, 32 | 8, 32 | 1, 4 | 7, 28 |
| A has accepted eight writes | 8, 32 | 8, 32 | 8, 32 | 0, 0 |
| B frees one write’s storage | 9, 36 | 8, 32 | 8, 32 | 0, 0 |
| First UpdateFC-P is lost | 9, 36 | 8, 32 | 8, 32 | 0, 0 |
| Periodic UpdateFC-P arrives | 9, 36 | 9, 36 | 8, 32 | 1, 4 |
| A accepts write 9 | 9, 36 | 9, 36 | 9, 36 | 0, 0 |

The ninth write waits until A learns that one header slot and four data units are available. A can then accept exactly one additional 64-byte write.

What if the same UpdateFC-P arrives again? A reloads 9 and 36. Its consumed counters are already 9 and 36, so availability stays zero. Duplicate advertisements cannot create additional capacity.

What if B frees a second write before the periodic refresh? B can advertise 10 and 40 directly. A can recover both returns from that one newer advertisement, even if it never received 9 and 36. This is why cumulative updates tolerate a lost DLLP.

## 11. Essential signals and verification checks

| Signal | What to look for in a waveform |
|---|---|
| `credits_initialized` | The peer’s starting limits and infinite flags have been captured. |
| `tlp_allowed` | The selected category has enough credits for the pending TLP. |
| `tlp_accepted` | One new TLP is charged to its category. |
| `*_consumed` | Cumulative usage advances on acceptance and holds during stalls. |
| `release_valid` | The local RX manager records the reported reusable space on this edge. |
| `rx_*_allocated` | Local cumulative grants advance for finite fields only. |
| `snapshot` | The offered group stays stable even if live allocations change. |
| `tx_dllp_valid && tx_dllp_ready` | One outgoing FC body transfers to the downstream interface. |
| `*_limit` | A received advertisement replaces the matching finite limit. |

For a focused simulation, hold downstream ready low, exhaust just one credit field, release storage, discard the first UpdateFC and wait for a periodic refresh. Then repeat an advertisement and verify that it creates no extra credits. Also check a finite counter rolling through zero, a release during a stalled group and a replay that leaves consumption unchanged.

The saved design expects valid credit requirements, validated incoming DLLPs and accurate release events from adjacent logic. It does not independently measure physical receive-buffer occupancy. Its checks depend on those interface contracts.

The simplest way to debug a stalled TLP is to follow three questions in order. Has the receiver freed the space? Has the transmitter learned the new limit? Has a new TLP already consumed that allowance?

## Reference

[PCI Express Base Specification, Revision 5.0](https://studylib.net/doc/28209168/pcie-gen5-spec), Section 2.6 on Flow Control, particularly the transmitter gating equations and the receiver update rules, and Chapter 3 on TLP replay. The examples use unscaled VC0 credits and the saved educational RTL. The preceding chapter is *Understanding Flow Control Initialization in PCIe*.
