# Understanding ACK/NAK Management in PCIe

While transmitting TLPs from one PCIe device to another, we need a mechanism to determine whether transmitted TLPs have been successfully received by the other device.

It is possible that a TLP gets corrupted during transmission, a TLP goes missing, or the receiver receives the same TLP multiple times due to retransmission.

To handle these scenarios, PCIe uses sequence numbers, Link CRC (LCRC), ACK DLLPs and NAK DLLPs.

Whenever we successfully receive a TLP, we need to acknowledge its reception. Similarly, whenever we detect a corrupted TLP or identify a missing TLP, we need to notify the transmitter to initiate retransmission.

We have divided ACK/NAK Management into five modules.

TX Side:

1. TX Sequence Number Generator (`pcie_tx_seq_num`)
2. TX ACK/NAK Handler (`pcie_tx_ack_nak_handler`)

RX Side:

3. RX Sequence Number Checker (`pcie_rx_seq_checker`)
4. ACK Timer (`pcie_ack_timer`)
5. ACK/NAK Generator (`pcie_ack_nak_gen`)

Let us understand the role of each module and how they work together.

### 1. TX Sequence Number Generator

The primary responsibility of the TX Sequence Number Generator is to assign a unique sequence number within the outstanding transmission window to every new TLP accepted from the Transaction Layer.

Why do we require sequence numbers?

Assume we transmit four TLPs consecutively.

If the receiver receives only three TLPs, how will it identify which TLP is missing?

Similarly, if we retransmit a TLP that the receiver has already successfully received, how will it identify that the received TLP is a duplicate?

To handle these scenarios, we assign a sequence number to every new TLP.

PCIe uses a 12-bit sequence number, allowing us to represent values from 0 to 4095.

We maintain a register called `tx_seq`, which represents the sequence number to be assigned to the next new TLP.

```verilog
reg [11:0] tx_seq;
```

Initially, we set `tx_seq` to zero.

Whenever we accept a new TLP, we assign the current sequence number to the TLP and increment the sequence number counter.

```verilog
if (tlp_accepted && seq_available)
    tx_seq <= tx_seq + 12'd1;
```

Assume we transmit six new TLPs.

| TLP | Assigned sequence number | Next tx_seq |
|---|---:|---:|
| TLP 0 | 0 | 1 |
| TLP 1 | 1 | 2 |
| TLP 2 | 2 | 3 |
| TLP 3 | 3 | 4 |
| TLP 4 | 4 | 5 |
| TLP 5 | 5 | 6 |

Each TLP consumes exactly one sequence number irrespective of its payload size or the number of flow control credits required.

For example, a TLP carrying a 16-byte payload consumes one data credit, whereas a TLP carrying a 64-byte payload consumes four data credits. However, both consume one sequence number each.

Whenever we retransmit a previously transmitted TLP, we reuse its original sequence number.

Why do we require a modulo counter?

Since PCIe devices can continuously transmit a large number of TLPs, we will eventually exhaust all 4096 sequence numbers.

Once the counter reaches 4095, the next increment causes it to roll over to zero.

```text
4093 → 4094 → 4095 → 0 → 1 → 2
```

A 12-bit register automatically provides modulo-4096 behaviour since any carry beyond the twelfth bit is discarded.

We also need to maintain information about the last successfully acknowledged TLP.

For this purpose, we use `ackd_seq`, which is maintained by the TX ACK/NAK Handler.

Initially, we have:

```verilog
tx_seq   = 12'h000;
ackd_seq = 12'hFFF;
```

Why do we initialize `ackd_seq` to 4095?

Since the first TLP will be assigned sequence number zero, the sequence number immediately preceding zero in modulo-4096 arithmetic is 4095.

This allows us to use the same expression for calculating outstanding TLPs during initialization and normal operation.

```verilog
assign outstanding_tlps = tx_seq - ackd_seq - 12'd1;
```

At initialization:

```text
Outstanding TLPs = (0 - 4095 - 1) mod 4096
                 = 0
```

Assume we transmit six TLPs with sequence numbers 0 to 5 and receive an ACK with sequence number 2.

```text
tx_seq           = 6
ackd_seq         = 2

Outstanding TLPs = 6 - 2 - 1
                 = 3
```

TLPs 3, 4 and 5 are still awaiting acknowledgement.

We subtract one because `tx_seq` represents the next sequence number to be assigned, whereas `ackd_seq` represents the last successfully acknowledged sequence number.

Why do we limit outstanding TLPs?

Since sequence numbers are reused after rollover, we need to limit the number of outstanding TLPs to prevent ambiguity between old and new sequence numbers.

PCIe permits a maximum of 2047 outstanding TLPs within this sequence number window. [studylib.net](https://studylib.net/doc/28209168/pcie-gen5-spec?utm_source=chatgpt.com)

```verilog
assign seq_available = (outstanding_tlps < 12'd2047);
```

Even if sufficient flow control credits are available, we cannot accept a new TLP when sequence numbers are unavailable.

In our implementation, the four-entry Replay Buffer imposes a much smaller practical limit.

The TX Sequence Number Generator therefore performs three primary operations.

1. Assign sequence numbers to new TLPs.
2. Calculate the number of outstanding TLPs.
3. Determine sequence number availability.

### 2. RX Sequence Number Checker

The primary responsibility of the RX Sequence Number Checker is to determine whether a received TLP is expected, duplicated, corrupted or out of sequence.

Similar to the transmitter, the receiver maintains a 12-bit register called `expected_seq`.

```verilog
reg [11:0] expected_seq;
```

This register represents the sequence number of the next TLP that the receiver expects to receive.

Initially, `expected_seq` is zero.

Whenever we receive a TLP, we first check its LCRC status and then compare its sequence number with `expected_seq`.

We need to handle four primary scenarios.

A. Reception of an expected TLP

Assume we are expecting a TLP with sequence number 3 and receive a TLP with sequence number 3.

If its LCRC is correct, we accept the TLP.

```verilog
assign accept_tlp = good_tlp &&
                    (rx_seq == expected_seq);
```

We forward the accepted TLP to the Transaction Layer and increment `expected_seq`.

```verilog
if (accept_tlp)
    expected_seq <= expected_seq + 12'd1;
```

We now expect a TLP with sequence number 4.

B. Reception of a corrupted TLP

Assume we are expecting TLP 3 and receive TLP 3 with an incorrect LCRC.

The LCRC Checker indicates corruption through `rx_bad_lcrc`.

```verilog
assign bad_lcrc = new_tlp && rx_bad_lcrc;
```

We discard the received TLP and notify the ACK/NAK Generator to schedule a NAK.

We do not increment `expected_seq` because we have not successfully received the expected TLP.

We continue expecting TLP 3.

LCRC verification takes priority over sequence number comparison because corruption could also affect the sequence number field.

C. Reception of a duplicate TLP

Assume we have successfully received TLPs 0, 1, 2 and 3.

```text
expected_seq = 4
```

We send an ACK DLLP acknowledging TLP 3. However, the ACK DLLP gets corrupted before reaching the transmitter.

The transmitter eventually experiences Replay Timer expiration and retransmits TLPs 0, 1, 2 and 3.

When we receive TLP 0 again, we need to identify that we have already processed this TLP.

For this purpose, we calculate the modulo distance between the expected and received sequence numbers.

```verilog
assign seq_distance = expected_seq - rx_seq;
```

In this example:

```text
seq_distance = 4 - 0
             = 4
```

For a valid TLP whose sequence number differs from the expected sequence number, a modulo distance from 1 to 2048 indicates a duplicate TLP. [studylib.net](https://studylib.net/doc/28209168/pcie-gen5-spec?utm_source=chatgpt.com)

```verilog
assign duplicate_tlp = good_tlp &&
                       (seq_distance != 12'd0) &&
                       (seq_distance <= 12'd2048);
```

We discard the duplicate TLP and schedule another ACK DLLP indicating the last successfully received in-order TLP.

We do not forward the duplicate TLP to the Transaction Layer because doing so could cause the same transaction to execute multiple times.

We also retain the current value of `expected_seq`.

D. Reception of an out-of-sequence TLP

Assume we have successfully received TLP 0 and TLP 1.

```text
expected_seq = 2
```

Instead of receiving TLP 2, we receive TLP 3.

This indicates that we are missing TLP 2.

```text
seq_distance = (2 - 3) mod 4096
             = 4095
```

Since the received TLP is neither the expected TLP nor a duplicate TLP, we identify a sequence gap.

```verilog
assign sequence_gap = good_tlp &&
                      (rx_seq != expected_seq) &&
                      !duplicate_tlp;
```

We discard TLP 3 and request a NAK DLLP.

We continue expecting TLP 2.

The following table summarizes the operation of the RX Sequence Number Checker.

| Received condition | Accept | Increment expected_seq | Response |
|---|---|---|---|
| Expected TLP | Yes | Yes | ACK through ACK scheduling |
| Duplicate TLP | No | No | Schedule ACK |
| Sequence gap | No | No | Schedule NAK |
| Bad LCRC | No | No | Schedule NAK |

The RX Sequence Number Checker generates four important signals.

```verilog
accept_tlp
duplicate_tlp
sequence_gap
bad_lcrc
```

These signals communicate the result of TLP verification to the ACK/NAK Generator.

### 3. ACK Timer

The primary responsibility of the ACK Timer is to determine when we should acknowledge successfully received TLPs.

Why do we require an ACK Timer?

Assume the transmitter continuously transmits ten TLPs.

We could send an ACK DLLP immediately after receiving each TLP. However, this would require transmitting ten ACK DLLPs.

Since PCIe supports cumulative acknowledgement, we can acknowledge multiple successfully received TLPs using a single ACK DLLP.

Assume we successfully receive TLPs 0, 1, 2, 3 and 4.

Instead of transmitting five individual ACK DLLPs, we can transmit a single ACK DLLP with sequence number 4.

This communicates that all TLPs up to and including TLP 4 have been successfully received in order.

However, how long should we wait before transmitting an ACK?

If we wait indefinitely, the transmitter may experience Replay Timer expiration or exhaust its available Replay Buffer space.

To handle this scenario, we maintain an ACK Timer.

In our simplified implementation, we begin counting when we accept the first TLP awaiting acknowledgement.

```verilog
if (accept_tlp)
    running <= 1'b1;
```

We have selected an ACK latency of eight clock cycles for our educational implementation.

Whenever we accept additional TLPs while the timer is running, we continue counting.

We do not restart the counter upon reception of every new TLP.

Otherwise, continuous reception of TLPs could indefinitely postpone acknowledgement.

Once the counter reaches its terminal value, we assert `ack_due`.

```verilog
assign ack_due = running && (count == 3'd7);
```

Consider the following example.

| Clock | Event | Counter after event |
|---|---|---:|
| 1 | Accept TLP 0 | 0 |
| 2 | Accept TLP 1 | 1 |
| 3 | Accept TLP 2 | 2 |
| 4 | No TLP | 3 |
| 5 | Accept TLP 3 | 4 |
| 6 | No TLP | 5 |
| 7 | Accept TLP 4 | 6 |
| 8 | No TLP | 7 |

At this point, `ack_due` becomes high and the ACK/NAK Generator can schedule an ACK DLLP with sequence number 4.

If the ACK/NAK Generator is unable to schedule the acknowledgement immediately, we retain `ack_due` until the request is scheduled.

Once an ACK or NAK is scheduled, the ACK Timer resets its counting interval.

```verilog
if (ack_nak_scheduled)
    count <= 3'd0;
```

One important point is that the ACK Timer counts elapsed clock cycles. It does not count the number of successfully received TLPs.

The actual PCIe ACK latency limit depends on the applicable link configuration. PCIe also permits acknowledgements to be scheduled earlier than the maximum latency limit. [studylib.net](https://studylib.net/doc/28209168/pcie-gen5-spec?utm_source=chatgpt.com)

### 4. ACK/NAK Generator

The primary responsibility of the ACK/NAK Generator is to determine whether we need to transmit an ACK or a NAK DLLP and identify the sequence number to be included inside it.

The ACK/NAK Generator receives information from two modules.

From the RX Sequence Number Checker:

```verilog
accept_tlp
duplicate_tlp
sequence_gap
bad_lcrc
expected_seq
```

From the ACK Timer:

```verilog
ack_timer_expire
```

A. When should we generate an ACK?

We need to generate an ACK in the following scenarios.

1. The ACK Timer reaches its acknowledgement deadline.
2. We receive a duplicate TLP.
3. A previously generated ACK request is pending.

```verilog
assign ack_request = duplicate_tlp ||
                     pending_ack ||
                     ack_timer_expire;
```

Why do we immediately schedule an ACK upon reception of a duplicate TLP?

Reception of a duplicate TLP could indicate that the transmitter did not receive our previous acknowledgement and has initiated retransmission.

Sending another ACK informs the transmitter about the latest successfully received TLP.

B. When should we generate a NAK?

We need to generate a NAK whenever we receive a corrupted TLP or identify a sequence gap.

```verilog
assign nak_request = bad_lcrc || sequence_gap;
```

Unlike normal cumulative acknowledgement, we do not wait for ACK Timer expiration before requesting a NAK.

We need to notify the transmitter as early as possible so that it can initiate replay.

C. Which sequence number should we send?

This is one of the most important concepts in ACK/NAK Management.

Both ACK and NAK DLLPs carry the sequence number of the last successfully received in-order TLP.

Assume we successfully receive TLPs 0, 1 and 2.

```text
expected_seq = 3
```

If we need to transmit an ACK, we transmit an ACK with sequence number 2.

If TLP 3 is corrupted, we transmit a NAK with sequence number 2.

The NAK communicates that all TLPs up to TLP 2 have been successfully received and retransmission should begin from TLP 3.

```verilog
ack_nak_seq <= expected_seq - 12'd1;
```

What happens if the first TLP itself is corrupted?

Initially:

```text
expected_seq = 0
```

Therefore:

```text
NAK sequence number = (0 - 1) mod 4096
                    = 4095
```

We transmit a NAK with sequence number `12'hFFF`, indicating that we are still expecting TLP 0.

D. What happens when we accept a TLP and schedule an ACK in the same clock cycle?

Assume our current `expected_seq` is 4.

In the same clock cycle, we receive TLP 4 successfully and the ACK Timer indicates that an ACK is due.

Since we use nonblocking assignments, `expected_seq` will be updated to 5 only after the active clock edge.

If we simply use:

```verilog
ack_nak_seq <= expected_seq - 12'd1;
```

We would acknowledge TLP 3 even though we have successfully received TLP 4.

To include the currently accepted TLP, we use:

```verilog
if (accept_tlp)
    ack_nak_seq <= expected_seq;
else
    ack_nak_seq <= expected_seq - 12'd1;
```

This allows us to acknowledge the latest successfully accepted TLP without waiting for an additional clock cycle.

E. What happens when ACK and NAK requests occur simultaneously?

Assume the ACK Timer expires in the same clock cycle in which we identify a corrupted TLP.

Both ACK and NAK requests could become high simultaneously.

Since the NAK already carries cumulative acknowledgement information, we prioritize the NAK in our implementation.

```verilog
ack_nak_is_nak <= send_nak;
```

If `send_nak` is high, we generate a NAK. Otherwise, we generate an ACK when an ACK request is available.

F. How do we handle downstream backpressure?

The DLLP Generator may be occupied transmitting another DLLP and may temporarily be unable to accept our ACK/NAK request.

For this purpose, we maintain an output register and a flag called `register_full`.

```verilog
assign ack_nak_valid = rst_n &&
                       dl_enable &&
                       register_full;
```

We can write a new ACK/NAK request into the output register under two conditions.

The register is currently empty, or the downstream logic is accepting the existing request in the current clock cycle.

```verilog
assign register_available = !register_full ||
                            ack_nak_ready;
```

We generate the register write enable using:

```verilog
assign wen_register = register_available &&
                      (send_ack || send_nak);
```

Whenever `wen_register` is asserted, we store the DLLP type and sequence number inside the output register.

If `ack_nak_valid` is high and `ack_nak_ready` is low, we retain the existing output values until the downstream logic accepts them.

G. Why do we require pending ACK and NAK registers?

Assume our output register already contains an ACK request and the downstream logic is unable to accept it.

During this period, we receive a corrupted TLP.

The `bad_lcrc` signal may remain asserted for only one clock cycle. If we do not remember this event, we could lose the NAK request.

For this purpose, we maintain:

```verilog
reg pending_ack;
reg pending_nak;
```

`pending_ack` remembers an ACK request that could not be scheduled immediately.

`pending_nak` remembers a NAK request that could not be scheduled immediately.

Since `ack_due` remains asserted until scheduling, we do not need `pending_ack` exclusively for timer expiration. However, it can capture single-cycle ACK requests generated by duplicate TLP detection.

We also need to avoid repeatedly scheduling NAKs for the same missing TLP.

For example, assume TLP 2 is corrupted and TLPs 3, 4 and 5 subsequently arrive.

All three subsequent TLPs will appear out of sequence because we are still expecting TLP 2.

PCIe uses a `NAK_SCHEDULED` indication to suppress repeated NAK scheduling until the expected TLP is successfully received. This is a separate responsibility from remembering an unscheduled NAK during backpressure. [studylib.net](https://studylib.net/doc/28209168/pcie-gen5-spec?utm_source=chatgpt.com)

Finally, the ACK/NAK Generator communicates with the DLLP Generator using four signals.

| Signal | Purpose |
|---|---|
| `ack_nak_valid` | Valid ACK/NAK request available |
| `ack_nak_is_nak` | Select ACK or NAK |
| `ack_nak_seq` | Last successfully received in-order sequence number |
| `ack_nak_ready` | DLLP Generator ready to accept the request |

The DLLP Generator subsequently constructs the complete DLLP, computes its CRC-16 and forwards it towards the Physical Layer.

### 5. TX ACK/NAK Handler

The primary responsibility of the TX ACK/NAK Handler is to process acknowledgement information received from the other device.

Until now, we have discussed how the receiver identifies successfully received TLPs and generates ACK/NAK DLLPs.

Let us now understand what happens when these DLLPs reach the original transmitter.

The DLLP Decoder verifies the received DLLP CRC and extracts the following information.

```verilog
rx_ack_nak_valid
rx_is_nak
rx_seq
```

The TX ACK/NAK Handler also receives `tx_seq` from the TX Sequence Number Generator.

We maintain a 12-bit register called `ackd_seq`.

```verilog
reg [11:0] ackd_seq;
```

This register represents the sequence number of the last TLP acknowledged by the receiver.

Initially:

```verilog
ackd_seq <= 12'hFFF;
```

The TX ACK/NAK Handler needs to answer four important questions.

1. How many TLPs are currently outstanding?
2. How many additional TLPs have been acknowledged?
3. Is the received acknowledgement valid?
4. Do we need to initiate replay?

A. Calculate outstanding TLPs

We calculate the number of outstanding TLPs using:

```verilog
assign outstanding_tlps = tx_seq - ackd_seq - 12'd1;
```

Assume we transmit six TLPs with sequence numbers 0 to 5.

```text
tx_seq   = 6
ackd_seq = 4095
```

Therefore:

```text
outstanding_tlps = (6 - 4095 - 1) mod 4096
                 = 6
```

B. Calculate acknowledgement advancement

Assume we receive an ACK DLLP with sequence number 2.

We need to determine how many additional TLPs have been acknowledged by this DLLP.

For this purpose, we use `ack_advance`.

```verilog
assign ack_advance = rx_seq - ackd_seq;
```

In our example:

```text
ack_advance = (2 - 4095) mod 4096
            = 3
```

This indicates that three additional TLPs have been acknowledged.

We can release TLPs 0, 1 and 2 from the Replay Buffer.

We subsequently update `ackd_seq` to 2.

Assume we receive another ACK with sequence number 4.

```text
ack_advance = 4 - 2
            = 2
```

We now release TLPs 3 and 4.

Only TLP 5 remains outstanding.

C. Validate the received acknowledgement

Assume we have transmitted TLPs with sequence numbers 0 to 5.

However, we receive an ACK DLLP with sequence number 8.

The receiver cannot acknowledge TLP 8 because we have not transmitted it.

If we blindly accept this acknowledgement, we could incorrectly release Replay Buffer entries and corrupt our sequence number tracking.

To prevent this, we validate the acknowledgement advancement against the number of outstanding TLPs.

```verilog
assign valid_seq = (ack_advance <= outstanding_tlps);
```

If the acknowledgement is invalid, we discard it, retain the previous `ackd_seq` and indicate a protocol error.

```verilog
protocol_error <= 1'b1;
```

PCIe permits an acknowledgement referring to an outstanding TLP or the current acknowledged sequence number. Other acknowledgement sequence numbers are treated as Data Link Protocol Errors. [studylib.net](https://studylib.net/doc/28209168/pcie-gen5-spec?utm_source=chatgpt.com)

D. Handle a duplicate ACK

Assume we have already received an ACK with sequence number 2.

```text
ackd_seq = 2
```

We receive another ACK with sequence number 2.

```text
ack_advance = 2 - 2
            = 0
```

This is a valid duplicate acknowledgement.

We do not release additional TLPs.

We do not restart the Replay Timer.

We do not reset the replay attempt counter.

A duplicate ACK provides no additional acknowledgement progress.

E. Handle a valid ACK

Whenever we receive a valid ACK indicating acknowledgement advancement, we update `ackd_seq` and communicate the number of acknowledged TLPs to the Replay Buffer.

```verilog
ackd_seq      <= rx_seq;
release_count <= ack_advance;
```

The Replay Buffer subsequently updates its release pointer and outstanding TLP count.

If additional TLPs remain outstanding, the Replay Timer restarts from zero.

Otherwise, the Replay Timer stops.

The Replay Controller also resets its replay attempt counter upon acknowledgement progress.

F. Handle a valid NAK

Assume we transmit six TLPs with sequence numbers 0 to 5.

The receiver successfully receives TLPs 0, 1 and 2. However, TLP 3 gets corrupted during transmission.

The receiver sends a NAK DLLP with sequence number 2.

Upon receiving this NAK, we need to perform two operations.

First, release TLPs 0, 1 and 2 because their successful reception has been acknowledged.

Second, initiate retransmission of TLPs 3, 4 and 5.

We determine whether any TLPs remain after processing the acknowledgement.

```verilog
assign tlps_remaining = (ack_advance < outstanding_tlps);
```

We generate the replay request using:

```verilog
replay_req <= rx_is_nak && tlps_remaining;
```

The Replay Controller receives this signal as `nak_req`.

An important observation is that a NAK can simultaneously acknowledge some TLPs and request retransmission of the remaining TLPs.

A NAK can also request retransmission without acknowledging any additional TLPs.

For example:

```text
ackd_seq    = 2
NAK sequence = 2
ack_advance = 0
```

If outstanding TLPs exist, we still need to initiate replay.

The following table summarizes the operation of the TX ACK/NAK Handler.

| Received DLLP | Release TLPs | Update ackd_seq | Request replay |
|---|---|---|---|
| Advancing ACK | Yes | Yes | No |
| Duplicate ACK | No | No | No |
| NAK with acknowledgement progress and remaining TLPs | Yes | Yes | Yes |
| NAK without progress and remaining TLPs | No | No | Yes |
| Invalid ACK/NAK | No | No | No |
| Corrupted DLLP | No | No | No |

Corrupted DLLPs are discarded during DLLP validation before reaching the handler.

### 6. How all five modules work together

```mermaid
flowchart TD
    subgraph TX["Device A — Transmitter"]
        A[TX Sequence Number Generator]
        B[Replay Buffer]
        C[TX ACK/NAK Handler]
        D[Replay Controller]
    end

    subgraph RX["Device B — Receiver"]
        E[RX Sequence Number Checker]
        F[ACK Timer]
        G[ACK/NAK Generator]
    end

    A -->|New TLP with sequence number| B
    B -->|Transmit TLP| E

    E -->|Accepted TLP| F
    E -->|Acceptance, duplicate or error| G
    F -->|ACK due| G
    G -->|ACK/NAK DLLP| C

    A -->|tx_seq| C
    C -->|ackd_seq| A
    C -->|Release count| B
    C -->|NAK request| D
    D -->|Replay request| B

    style A fill:#DBEAFE,stroke:#2563EB,color:#1E40AF
    style B fill:#F1F5F9,stroke:#64748B,color:#1E293B
    style C fill:#DCFCE7,stroke:#16A34A,color:#166534
    style D fill:#F1F5F9,stroke:#64748B,color:#1E293B
    style E fill:#DBEAFE,stroke:#2563EB,color:#1E40AF
    style F fill:#FEF3C7,stroke:#D97706,color:#92400E
    style G fill:#DCFCE7,stroke:#16A34A,color:#166534
```

The diagram abstracts packet formatting, CRC computation, DLLP decoding and Physical Layer operations to focus on acknowledgement management.

Both PCIe devices implement TX-side and RX-side acknowledgement management since communication is bidirectional.

### 7. Complete example of successful transmission

Assume Device A wants to transmit four TLPs to Device B.

Initially, Device A maintains:

```text
tx_seq   = 0
ackd_seq = 4095
```

Device B maintains:

```text
expected_seq = 0
```

Device A checks flow control credits, sequence number availability and Replay Buffer space.

The TX Sequence Number Generator assigns sequence numbers 0, 1, 2 and 3 to the four TLPs.

We compute the LCRC, store copies of the transmitted TLPs inside the Replay Buffer and forward them towards Device B.

Upon completion of the first TLP transmission, Device A starts its Replay Timer.

Device B receives TLP 0.

The RX Sequence Number Checker verifies its LCRC status and compares its sequence number with `expected_seq`.

Since both match, we accept TLP 0, forward it to the Transaction Layer and increment `expected_seq` to 1.

The ACK Timer begins counting.

Device B subsequently receives TLPs 1, 2 and 3 successfully.

The RX Sequence Number Checker increments `expected_seq` to 4.

The ACK Timer continues counting.

Once the ACK Timer reaches its terminal count, it asserts `ack_due`.

The ACK/NAK Generator calculates:

```text
ACK sequence number = expected_seq - 1
                    = 4 - 1
                    = 3
```

Device B transmits an ACK DLLP with sequence number 3.

Device A receives the ACK DLLP, verifies its CRC and forwards the decoded acknowledgement to the TX ACK/NAK Handler.

The handler calculates:

```text
outstanding_tlps = (4 - 4095 - 1) mod 4096
                 = 4

ack_advance      = (3 - 4095) mod 4096
                 = 4
```

Since the acknowledgement is valid, we update:

```text
ackd_seq      = 3
release_count = 4
```

The Replay Buffer releases all four TLPs in a single clock cycle.

The Replay Timer stops.

The Replay Controller clears its replay attempt counter.

We are now ready to continue normal transmission.

Observe that we have successfully acknowledged four TLPs using a single ACK DLLP.

### 8. Complete example of corrupted TLP handling

Assume Device A transmits TLPs 0, 1, 2 and 3.

Device B successfully receives TLP 0 and TLP 1.

```text
expected_seq = 2
```

However, TLP 2 gets corrupted during transmission.

The LCRC Checker identifies the corruption.

The RX Sequence Number Checker asserts:

```verilog
bad_lcrc = 1'b1;
```

We discard TLP 2 and retain `expected_seq` at 2.

The ACK/NAK Generator immediately requests a NAK DLLP.

```text
NAK sequence number = expected_seq - 1
                    = 2 - 1
                    = 1
```

Meanwhile, TLP 3 may already be travelling towards Device B.

Upon receiving TLP 3, the RX Sequence Number Checker identifies a sequence gap because it is still expecting TLP 2.

We discard TLP 3 and suppress an additional NAK for the same missing TLP if one has already been scheduled.

Device A receives the NAK DLLP with sequence number 1.

The TX ACK/NAK Handler calculates:

```text
outstanding_tlps = 4
ack_advance      = 2
tlps_remaining   = 1
```

It generates:

```text
release_count = 2
replay_req    = 1
```

The Replay Buffer releases TLP 0 and TLP 1.

The Replay Controller initiates retransmission of TLP 2 and TLP 3 using their original sequence numbers.

Device B successfully receives TLP 2.

Since its sequence number matches `expected_seq`, we accept it, increment `expected_seq` to 3 and clear the NAK suppression condition.

We subsequently receive TLP 3 successfully and increment `expected_seq` to 4.

The ACK/NAK Generator schedules an ACK with sequence number 3.

Device A processes the ACK and releases the remaining two TLPs from the Replay Buffer.

This completes recovery from TLP corruption.

### 9. Complete example of a lost ACK DLLP

Assume Device A transmits four TLPs with sequence numbers 0 to 3.

Device B successfully receives all four TLPs and forwards them to its Transaction Layer.

```text
expected_seq = 4
```

Device B sends an ACK DLLP with sequence number 3.

However, the ACK DLLP gets corrupted before reaching Device A.

Device A detects the incorrect DLLP CRC and discards the acknowledgement.

Since no valid acknowledgement has been received, all four TLPs remain inside the Replay Buffer.

Eventually, the Replay Timer expires and the Replay Controller initiates retransmission.

Device B receives TLP 0 again.

```text
expected_seq = 4
rx_seq       = 0

seq_distance = 4 - 0
             = 4
```

The RX Sequence Number Checker identifies TLP 0 as a duplicate.

Device B discards the duplicate TLP and schedules another ACK DLLP with sequence number 3.

Notice that we acknowledge TLP 3 even though we have just received duplicate TLP 0 because TLP 3 is the last successfully received in-order TLP.

Device A receives this ACK and releases all four TLPs from the Replay Buffer.

Any remaining duplicate TLPs arriving at Device B are discarded.

This mechanism ensures that retransmission caused by a lost acknowledgement does not result in repeated execution of the same transaction.

### 10. Difference between ACK Timer and Replay Timer

Both timers play an important role in reliable delivery, but they operate on opposite sides of the communication.

| Parameter | ACK Timer | Replay Timer |
|---|---|---|
| Location | RX side | TX side |
| Purpose | Schedule acknowledgement | Detect missing acknowledgement |
| Start | First accepted TLP awaiting ACK | Completion of first outstanding TLP transmission |
| Additional TLPs | Continue counting | Continue counting |
| Expiration | Generate ACK request | Generate replay request |
| Output | `ack_due` | `replay_timeout` |
| Reset or restart | ACK/NAK scheduling | Acknowledgement progress or first replay transmission completion |

The ACK Timer ensures that the receiver acknowledges successfully received TLPs within the permitted time.

The Replay Timer ensures that the transmitter does not wait indefinitely for acknowledgement.

### 11. Essential signals to remember

| Signal | Represents |
|---|---|
| `tx_seq` | Next sequence number to be assigned |
| `ackd_seq` | Last sequence number acknowledged by the receiver |
| `expected_seq` | Next sequence number expected by the receiver |
| `rx_seq` | Received sequence number in the relevant TLP or DLLP |
| `outstanding_tlps` | Number of transmitted TLPs awaiting acknowledgement |
| `seq_available` | Availability of a new sequence number |
| `seq_distance` | Modulo distance used for received TLP classification |
| `accept_tlp` | Successfully received expected TLP |
| `duplicate_tlp` | Previously accepted TLP received again |
| `sequence_gap` | Missing or out-of-sequence TLP detected |
| `bad_lcrc` | Corrupted TLP detected |
| `ack_due` | Acknowledgement deadline reached |
| `ack_nak_seq` | Sequence number to be included in ACK/NAK DLLP |
| `ack_advance` | Number of additionally acknowledged TLPs |
| `release_count` | Number of Replay Buffer entries to release |
| `replay_req` | Request to initiate retransmission |
| `protocol_error` | Invalid acknowledgement sequence number detected |

### 12. Summary

The TX Sequence Number Generator maintains information about which sequence number should be assigned to the next new TLP.

The RX Sequence Number Checker determines whether a received TLP should be accepted or discarded.

The ACK Timer determines when successfully received TLPs should be acknowledged.

The ACK/NAK Generator determines which acknowledgement to send and which sequence number to include inside it.

The TX ACK/NAK Handler determines which transmitted TLPs have been successfully acknowledged, which Replay Buffer entries can be released and whether retransmission is required.

Together, these five modules provide the acknowledgement mechanism required for reliable, in-order and duplicate-free delivery of TLPs across a PCIe link.

**One fundamental concept to remember is that the transmitter maintains the next sequence number to be transmitted, the receiver maintains the next sequence number expected, and ACK/NAK DLLPs communicate the last successfully received in-order sequence number.**

For our current educational RTL, the eight-cycle timer is an illustrative configuration. Repeated NAK suppression, timer configuration, simultaneous event handling and integrated verification still need to be confirmed before treating the implementation as protocol-complete.
