# Understanding Flow Control Initialization in PCIe

Assume Device A is ready to transmit a Memory Write to Device B. The Physical Layer has established the link, but A still needs to know how much space B has advertised for receiving the header and payload.

Device B has the same question about Device A. Each device knows its own receive capacity. During Flow Control Initialization, both devices advertise that capacity and learn what the other end can receive.

Our PCIe Gen1/Gen2 design uses Virtual Channel 0 (VC0) and unscaled credits. We will follow initialization from Data Link enable through `fc_init_done`. The reference ends at that handoff.

The two phases answer different questions.

- **InitFC1** — Have we recorded the other device’s initial credits for all three traffic categories?
- **InitFC2** — Have we seen evidence that the other device has also finished collecting initial credits?

This distinction explains why transmitting three DLLPs alone cannot complete initialization.

## 1. What information do we exchange?

PCIe maintains separate header and data credit values for Posted, Non-Posted and Completion traffic. One header credit represents space for one TLP header. One data credit represents 16 bytes of payload space.

Our initialization module uses the following default parameters.

| Traffic category | Example | Header parameter | Data parameter |
|---|---|---|---|
| Posted (P) | Memory Write | `PH = 8` | `PD = 32` |
| Non-Posted (NP) | Memory Read request | `NPH = 4` | `NPD = 4` |
| Completion (Cpl) | Completion with Data | `CPLH = 0` | `CPLD = 0` |

With these defaults, our receiver advertises space for eight Posted headers and 32 × 16 = 512 bytes of Posted payload. These are separate quantities. The advertisement does not specify a fixed payload size for each header.

A Memory Read request has no data payload. Other Non-Posted requests can carry data, which is why the Non-Posted class also has a data field.

Why are both Completion parameters zero?

During initialization, an all-zero credit field advertises infinite credits for that field. Our endpoint example advertises infinite Completion header and data credits. The endpoint still needs a way to accommodate returning Completions. The encoding does not imply physically unlimited memory.

The distinction matters in RTL. Before receiving a Completion advertisement, our capture registers contain zero because they were reset. After receiving a valid Completion advertisement, they may still contain zero. Only the reception flag tells us whether we have learned the value.

## 2. Which modules participate?

Three RTL modules and one shared definitions file participate in our initialization path.

| RTL component | Responsibility during initialization |
|---|---|
| `pcie_datalink_defs.vh` | Defines VC0 DLLP types and functions for packing and extracting fields. |
| `pcie_flow_ctrl_init` | Sends both initialization groups, captures peer credits and determines when each phase is complete. |
| `pcie_fc_tx_mux` | Connects the initialization source to the outgoing FC DLLP interface and returns the downstream ready signal. |
| `pcie_rx_flow_ctrl` | Connects the initialization block to the receive inputs and TX multiplexer, and exposes the results to the rest of the design. |

The initialization block handles both directions concurrently. Its outgoing DLLPs describe our local receiver. Its incoming DLLPs describe the peer’s receiver and provide the initial limits for our transmitter.

## 3. DLLP definitions and field extraction

Each initialization DLLP carries a header value and a data value for one traffic category. We therefore need three DLLP types per phase to communicate all six values.

| Traffic category | InitFC1 type for VC0 | InitFC2 type for VC0 |
|---|---|---|
| Posted | `InitFC1_P` · 0x40 | `InitFC2_P` · 0xC0 |
| Non-Posted | `InitFC1_NP` · 0x50 | `InitFC2_NP` · 0xD0 |
| Completion | `InitFC1_Cpl` · 0x60 | `InitFC2_Cpl` · 0xE0 |

Our shared definitions file provides `set_fc_dllp()` to construct the 32-bit DLLP body. For example, the first Posted advertisement is generated using

```verilog
tx_dllp = set_fc_dllp(InitFC1_P, PH, PD);
```

The 32-bit body contains the 8-bit DLLP type, 8-bit HdrFC field, 12-bit DataFC field and four bits set to zero for unscaled operation. The body excludes the DLLP CRC-16 and Physical Layer framing.

The receiver extracts the same information using three helper functions.

```verilog
assign rx_type    = get_dllp_type(rx_dllp);
assign rx_hdr_fc  = get_hdr_fc(rx_dllp);
assign rx_data_fc = get_data_fc(rx_dllp);
```

The field widths and the permitted finite initial values are different. For unscaled operation the maximum finite initial advertisement is 127 header credits or 2047 data credits per class. Zero has the special meaning described earlier.

## 4. Starting the initialization FSM

For VC0, the Data Link Layer starts Flow Control Initialization on entering DL_Init. Our module uses `dl_enable` to start the FSM. The surrounding Data Link control logic must provide this enable before initialization finishes.

On reset, the FSM enters `IDLE`. It clears the captured credit registers, the three reception flags and `fi2`. When `dl_enable` is asserted, the FSM moves to `FC_INIT1_P`.

We block local transmission of new VC0 TLPs throughout both initialization phases. Initialization DLLPs must still be able to reach the outgoing interface. If we gate those DLLPs with `fc_init_done`, neither device can complete the exchange.

Our eight RTL states implement two protocol phases, an idle state and a completion state.

| State | What the local device does |
|---|---|
| `IDLE` | Waits for enable. |
| `FC_INIT1_P` | Offers the initial Posted advertisement. |
| `FC_INIT1_NP` | Offers the initial Non-Posted advertisement. |
| `FC_INIT1_CPL` | Offers the initial Completion advertisement and checks `fi1` on acceptance. |
| `FC_INIT2_P` | Offers the phase-two Posted advertisement. |
| `FC_INIT2_NP` | Offers the phase-two Non-Posted advertisement. |
| `FC_INIT2_CPL` | Offers the phase-two Completion advertisement and checks `fi2` on acceptance. |
| `FC_COMPLETE` | Asserts `fc_init_done` while enabled and stops offering initialization DLLPs. |

## 5. InitFC1 — Learning the other device’s credits

During the first phase, we repeatedly transmit the following group in order.

**InitFC1-P → InitFC1-NP → InitFC1-Cpl**

At the same time, we listen for advertisements from the other device. The two devices do not need to be in the same transmit state. We could be transmitting a Posted advertisement while receiving a Non-Posted advertisement.

How do we know when to move to the next transmit state?

```verilog
assign tx_done = tx_dllp_valid && tx_dllp_ready;
```

Here, `tx_done` means that the downstream interface accepted the current DLLP body. It does not indicate that the peer has received it. It is also distinct from the final-symbol TLP completion event used by the Replay Timer.

Assume we are offering InitFC1-NP and the downstream logic deasserts `tx_dllp_ready` for three cycles. We hold the state, valid signal and DLLP contents until a transfer occurs. The receive logic can still capture incoming advertisements during that stall.

How do we record incoming credits?

When a validated initialization DLLP arrives, we decode its type, store the two credit fields and set the corresponding reception flag. For example, the Posted branch of our capture logic is

```verilog
InitFC1_P, InitFC2_P: begin
    rx_fc_ph <= rx_hdr_fc;
    rx_fc_pd <= rx_data_fc;
    rx_p     <= 1'b1;
end
```

The other two branches follow the same pattern.

| Received advertisement | Header register | Data register | Reception flag |
|---|---|---|---|
| InitFC1-P or InitFC2-P | `rx_fc_ph` | `rx_fc_pd` | `rx_p` |
| InitFC1-NP or InitFC2-NP | `rx_fc_nph` | `rx_fc_npd` | `rx_np` |
| InitFC1-Cpl or InitFC2-Cpl | `rx_fc_cplh` | `rx_fc_cpld` | `rx_cpl` |

In the saved RTL, capture is enabled in phase one and also in `IDLE` when the link is enabled. The latter allows us to capture an advertisement on the clock edge that starts initialization.

Why maintain three flags instead of counting three received DLLPs?

Assume we receive Posted, Non-Posted and another Posted advertisement. Three packets have arrived, but we still have no Completion information. A packet counter would incorrectly indicate that initialization could advance.

Our RTL checks class coverage directly.

```verilog
assign fi1 = rx_p && rx_np && rx_cpl;
```

Repeated advertisements for one class refresh that class’s registers. They never substitute for a missing class. We also do not add the repeated values together.

At the end of the local InitFC1 group, the FSM checks `fi1`. If it is low, we return to `FC_INIT1_P`. If it is high, we enter `FC_INIT2_P`.

## 6. Why do we need InitFC2?

Assume Device A has received all three advertisements from Device B. A now knows how much space B has advertised.

However, B may have missed A’s Non-Posted advertisement. A has received a complete set, but B is still waiting for one class.

How can A help B finish if A has already left InitFC1?

During InitFC2, A transmits the same initial credit values using the second set of DLLP types.

**InitFC2-P → InitFC2-NP → InitFC2-Cpl**

A device still in phase one can extract the missing values from either InitFC1 or InitFC2. In our example, B can use A’s InitFC2-NP to fill the missing Non-Posted entry.

The InitFC2 type also communicates something important. A could enter phase two only after recording all three of B’s advertisements. When B sees A transmitting InitFC2, it has evidence that A has already learned B’s initial credits.

This is how both directions converge without requiring a separate ACK for each initialization DLLP.

## 7. InitFC2 — Recognizing peer readiness

Once our local FSM enters phase two, we already have the peer’s six initial values. We stop overwriting the captured credit registers with incoming initialization advertisements.

We now look for evidence that the peer has reached phase two or progressed beyond it. In the saved RTL the relevant condition is

```verilog
if (fc_init2) begin
    if (rx_initfc2 || rx_updatefc || rx_tlp_valid)
        fi2 <= 1'b1;
end
```

Any one of the following events for VC0 is sufficient.

- An InitFC2 DLLP of any class indicates that the peer has collected our three advertisements.
- An UpdateFC DLLP indicates that the peer has already progressed to normal operation.
- A valid TLP on VC0 also shows that the peer has advanced beyond initialization.

The second and third conditions prevent us from waiting indefinitely for another InitFC2 DLLP after the peer has already moved on. We mention UpdateFC here only because receiving it can complete phase two.

Why do we need all three classes for `fi1` but only one event for `fi2`?

Phase one collects three distinct pairs of numbers. Phase two establishes one fact about the peer’s progress. A single qualifying event establishes that fact.

Our RTL retains `fi2` once set. At the end of the local InitFC2 group, the FSM either repeats the group or enters `FC_COMPLETE`.

```verilog
assign fc_init_done = (state == FC_COMPLETE) && dl_enable;
```

The flag `fi2` can therefore become high before `fc_init_done`. The FSM still has to finish its current group.

## 8. TX multiplexer and wrapper

The initialization FSM produces the outgoing DLLP body. The TX multiplexer determines whether that body reaches the shared FC output.

In `pcie_rx_flow_ctrl`, the initializer’s local TX ports connect to `init_dllp`, `init_dllp_valid` and `init_dllp_ready`. While enabled and initialization is incomplete, `pcie_fc_tx_mux` makes the following connections.

```verilog
tx_dllp         = init_dllp;
tx_dllp_valid   = init_dllp_valid;
init_dllp_ready = tx_dllp_ready;
```

Returning the ready signal to the selected source is just as important as forwarding its data. Otherwise, the FSM could advance to the next advertisement before the current one was accepted.

The wrapper also passes the incoming DLLP body, its valid indication and the received TLP indication to the initializer. It exposes `fi1`, `fi2`, `fc_init_done` and the six peer credit values.

Although the wrapper is named `pcie_rx_flow_ctrl`, it also has an outgoing DLLP interface. Our receiver uses that interface to tell the remote transmitter how much receive capacity we offer.

## 9. Complete example with a missing advertisement

Assume Device A uses our default parameters. Device B advertises different Posted and Non-Posted values so that we can see which values belong to which device.

| Advertisement | Device A sends | Device B sends |
|---|---|---|
| Posted | 8 headers, 32 data units | 12 headers, 48 data units |
| Non-Posted | 4 headers, 4 data units | 6 headers, 4 data units |
| Completion | 0, 0 (infinite) | 0, 0 (infinite) |

**Step 1. Both devices enter InitFC1.** Each device begins sending Posted, Non-Posted and Completion advertisements. Neither device needs to wait for the other to transmit first.

**Step 2. A receives a complete set.** A records B’s Posted values of 12 and 48, Non-Posted values of 6 and 4, and Completion values of 0 and 0. All three reception flags are high. A’s `fi1` becomes 1.

Notice that A’s `rx_fc_ph` now contains 12, even though A’s own `PH` parameter is 8. A advertises 8 to B and learns 12 from B.

**Step 3. B misses A’s Non-Posted DLLP.** Suppose its CRC check fails and the decoder discards it. B has received A’s Posted and Completion advertisements. Its flags are `rx_p = 1`, `rx_np = 0` and `rx_cpl = 1`. B’s `fi1` remains 0.

**Step 4. A enters InitFC2 while B repeats InitFC1.** A sends InitFC2-P, InitFC2-NP and InitFC2-Cpl. B can still decode these packets during phase one. When B receives InitFC2-NP, it records 4 header and 4 data credits and sets `rx_np`. B now has all three classes.

**Step 5. B enters InitFC2.** In the saved implementation, the early InitFC2-NP filled B’s missing credit entry while B was in phase one. It did not set B’s `fi2`. B waits for a qualifying event while actually in phase two.

**Step 6. Both devices establish peer readiness.** A receives B’s InitFC2-P and sets `fi2`. B receives another InitFC2 advertisement from A while B is in phase two and also sets `fi2`. If A finishes first, a subsequent valid VC0 TLP or UpdateFC from A can serve the same purpose for B.

**Step 7. Each device finishes its local group.** On acceptance of its final InitFC2-Cpl with `fi2` already high, each FSM enters `FC_COMPLETE`. Each device asserts its own `fc_init_done`. The two completion indications need not occur on the same clock cycle.

## 10. RTL details worth checking in simulation

**Reception on the last clock of a group.** Suppose the final missing advertisement arrives on the same rising edge that accepts our outgoing InitFC1-Cpl. The FSM evaluates the old reception flags at that edge. The new flag becomes visible after the edge, so this implementation can send one additional InitFC1 group. The same situation can occur when `fi2` is first registered. An extra group in this case follows from the register timing.

**Repeated or corrupted advertisements.** Only a validated DLLP should assert `rx_dllp_valid`. A corrupt advertisement must leave the reception flags unchanged. If a later group contains a valid replacement, the exchange can proceed. The initializer itself does not calculate the DLLP CRC.

**An early InitFC2.** The saved version accepts its credit fields while in phase one but has no `early_initfc2` register. An alternative design discussed earlier remembers that event for phase two. Expect different waveforms if using that variant.

**A stalled transmitter.** While ready is low, verify that the outgoing DLLP remains stable and that incoming valid advertisements are still captured. PCIe requires each three-packet group to be transmitted at least once within every 34 µs of its active initialization phase, excluding time in LTSSM Recovery or Configuration. The FSM offers packets continuously. The surrounding scheduler must ensure actual transmission meets that deadline.

**Reset or Data Link disable.** Assert reset or sample `dl_enable = 0` partway through a group. The FSM must return to `IDLE`, clear the learned values and flags, and start a fresh exchange when re-enabled. A previous initialization must not satisfy the new handshake.

**Completion handoff.** Verify that the initial credit outputs remain stable in `FC_COMPLETE`, that the initializer stops asserting its DLLP valid signal and that the TX multiplexer stops selecting it.

## 11. Essential signals at a glance

| Signal | Question it answers |
|---|---|
| `dl_enable` | May the initialization FSM run? |
| `tx_dllp_valid` | Is the current outgoing DLLP body available? |
| `tx_dllp_ready` | Can the next stage accept it? |
| `tx_done` | Did the current outgoing body transfer at this interface? |
| `rx_dllp_valid` | Is a validated incoming DLLP available for decoding? |
| `rx_p`, `rx_np`, `rx_cpl` | Which peer credit classes have we recorded? |
| `rx_fc_*` | What initial credit values did the peer advertise? |
| `fi1` | Have we collected all three classes? |
| `fi2` | Have we observed a qualifying phase-two event? |
| `fc_init_done` | Has our FSM completed the exchange while enabled? |

The key distinction is between sending our information and learning the peer’s information. A local TX handshake advances the packet sequence. Incoming advertisements establish `fi1`. Evidence of the peer’s readiness establishes `fi2`. Our FSM then finishes the local group and asserts `fc_init_done`.

## Reference

[PCI Express Base Specification, Revision 5.0](https://studylib.net/doc/28209168/pcie-gen5-spec), Section 3.4.1, “Flow Control Initialization State Machine Rules,” and the initial credit advertisement rules in Section 2.6. The discussion uses the unscaled VC0 behavior applicable to this Gen1/Gen2 example. State names, capture timing and parameter defaults describe the educational RTL.
