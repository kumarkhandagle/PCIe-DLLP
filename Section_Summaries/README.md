# Understanding Replay Management in PCIe

While transmitting TLPs from one PCIe device to another, it is possible that a TLP gets corrupted during transmission. It is also possible that the receiver successfully receives a TLP and sends an ACK DLLP, but the ACK DLLP gets corrupted before reaching the transmitter.

In both scenarios, we need a mechanism to ensure reliable delivery of TLPs.

PCIe handles these scenarios through Replay Management inside the Data Link Layer.

We have divided Replay Management into three modules.

1. Replay Buffer (`pcie_replay_buffer`)
2. Replay Timer (`pcie_replay_timer`)
3. Replay Controller (`pcie_replay_ctrl`)

Let us understand the role of each module and how they work together.

### 1. Replay Buffer

The primary responsibility of the Replay Buffer is to maintain a copy of every transmitted TLP until its successful reception is acknowledged by the other device.

Whenever we receive a new TLP from the Transaction Layer, we check the availability of flow control credits, sequence numbers and Replay Buffer space.

Once the TLP is accepted, we assign a sequence number, compute its LCRC, store a copy inside the Replay Buffer and forward it towards the Physical Layer.

The Replay Buffer performs three primary operations.

A. Write operation

Whenever we accept a new TLP, we store it inside the memory location indicated by `wr_ptr` and increment the write pointer.

```verilog
if (tlp_valid && tlp_ready)
    wr_ptr <= wr_ptr + 2'd1;
```

We also maintain `tlp_count` to track the number of TLPs currently stored inside the buffer.

Assume we transmit four TLPs with sequence numbers 0, 1, 2 and 3.

Our Replay Buffer now contains four unacknowledged TLPs.

B. Release operation

Assume we receive an ACK DLLP with sequence number 1.

Since acknowledgements in PCIe are cumulative, this indicates that TLP 0 and TLP 1 have been successfully received.

The TX ACK/NAK Handler computes `release_count` as 2 and communicates this information to the Replay Buffer.

We can release both TLPs in a single clock cycle by directly moving the release pointer.

```verilog
assign next_head = release_ptr + released_num[1:0];
```

We do not need to physically erase the contents of memory. Moving the release pointer makes those memory locations available for storing new TLPs.

We also update the number of outstanding TLPs.

```verilog
assign count_after_release = tlp_count - released_num;
```

Our Replay Buffer now contains two outstanding TLPs with sequence numbers 2 and 3.

C. Replay read operation

Whenever we receive a replay request from the Replay Controller, we initialize the replay pointer and the number of TLPs to be retransmitted.

```verilog
replay_ptr  <= next_head;
replay_left <= count_after_release;
```

We begin reading from the oldest unacknowledged TLP and continue reading sequentially in the original transmission order.

```verilog
if (read_tlp) begin
    replay_ptr  <= replay_ptr + 2'd1;
    replay_left <= replay_left - 3'd1;
end
```

Unlike the release operation, replay reads require multiple clock cycles since we need to individually forward each stored TLP to the downstream logic.

If the downstream logic is unable to accept a TLP, we retain the current replay pointer and wait until it becomes ready.

We use three important signals to communicate Replay Buffer status.

```verilog
assign outstanding  = (count_after_release != 0);
assign progress     = enabled && (replay_left != 0);
assign ack_progress = (released_num != 0);
```

`outstanding` indicates that previously stored TLPs remain unacknowledged.

`progress` indicates that replay reads are pending. It remains asserted throughout the replay read operation, including downstream stalls.

`ack_progress` indicates that one or more acknowledged TLPs are being released.

One important point is that reading a TLP during replay does not remove it from the Replay Buffer. We still need to wait for acknowledgement from the receiver.

### 2. Replay Timer

The primary responsibility of the Replay Timer is to prevent the transmitter from waiting indefinitely for acknowledgement of transmitted TLPs.

Assume we transmit four TLPs and the receiver successfully receives all four TLPs.

The receiver sends an ACK DLLP acknowledging their successful reception. However, the ACK DLLP gets corrupted during transmission and is discarded by the transmitter.

Since we have neither received a valid ACK nor a NAK, we could continue waiting indefinitely.

Meanwhile, our Replay Buffer remains occupied and eventually prevents acceptance of new TLPs.

To handle this scenario, we maintain a Replay Timer.

When should we start the Replay Timer?

We begin running the Replay Timer upon transmission of the last symbol of a TLP, provided the timer is not already running.

We receive this information from the PHY TX datapath through `tx_done`.

```verilog
else if (tx_done)
    running <= 1'b1;
```

We cannot simply start the timer whenever we write a TLP into the Replay Buffer because the TLP may still be waiting inside the downstream transmission pipeline.

Assume we are transmitting four TLPs consecutively.

When TLP 0 transmission completes, we start the Replay Timer.

When TLP 1, TLP 2 and TLP 3 transmission completes, we continue counting.

We do not restart the timer upon transmission of every new TLP. Otherwise, continuous transmission of new TLPs could postpone detection of a missing acknowledgement.

What happens when we receive an ACK?

Assume our Replay Timer has reached a count of 5 and we receive an ACK acknowledging two out of four outstanding TLPs.

The Replay Buffer releases two TLPs and asserts `ack_progress`.

We restart the counter from zero.

```verilog
else if (ack_progress)
    count <= 3'd0;
```

Since two TLPs are still outstanding, the timer continues running.

If the ACK acknowledges all four TLPs, `outstanding` becomes zero. We stop the timer and clear the counter.

A duplicate ACK does not restart the timer because it does not acknowledge any additional TLPs.

What happens when the Replay Timer expires?

For our simplified implementation, we have selected an eight-clock-cycle timeout.

```verilog
assign replay_timeout = rst_n && dl_enable &&
                        running && outstanding &&
                        !ack_progress && !nak_req &&
                        (count == 3'd7);
```

Once the timer expires, we notify the Replay Controller through `replay_timeout` and stop the timer.

Similarly, when we receive a valid NAK initiating replay, we stop and clear the timer.

We restart the timer upon completion of the first retransmitted TLP. Subsequent retransmissions continue counting without restarting the timer.

These timer operations follow the PCIe replay timing rules. The actual timeout value must be selected according to the applicable PCIe configuration. [studylib.net](https://studylib.net/doc/28209168/pcie-gen5-spec?utm_source=chatgpt.com)

### 3. Replay Controller

The primary responsibility of the Replay Controller is to coordinate the entire retransmission operation.

We have two scenarios that initiate replay.

The first scenario is reception of a valid NAK DLLP indicating that retransmission is required.

The second scenario is expiration of the Replay Timer.

```verilog
assign trigger_replay = nak_req || replay_timeout;
```

At first glance, we could directly connect these signals to the replay request input of the Replay Buffer.

However, before beginning retransmission, we need to ensure that previously accepted TLPs have completed transmission, prevent acceptance of new TLPs, maintain the number of replay attempts and handle additional replay requests.

We have implemented the Replay Controller using five states.

A. IDLE

During normal operation, the Replay Controller remains in IDLE and continuously monitors `nak_req` and `replay_timeout`.

Whenever either signal becomes high, we assert `replay_busy` and move to DRAIN.

```verilog
IDLE: begin

    if (trigger_replay) begin
        replay_busy = 1'b1;
        next_state  = DRAIN;
    end

end
```

We use `replay_busy` in the top-level TX admission logic.

```verilog
assign tx_ready = dl_enable &&
                  fc_available &&
                  seq_available &&
                  tlp_ready &&
                  !replay_busy;
```

This prevents acceptance of new TLPs while Replay Management is ongoing.

B. DRAIN

Assume we receive a NAK while transmitting TLP 3.

We cannot abruptly terminate the transmission of TLP 3 and begin retransmitting previously stored TLPs.

Instead, we wait for the current transmission to complete.

The PHY TX datapath communicates this information through `tx_busy`, which also accounts for previously queued TLPs in our architecture.

As long as `tx_busy` remains high, we remain in DRAIN.

While waiting, it is possible that we receive an ACK acknowledging all remaining TLPs. In such a scenario, `outstanding` becomes zero and we return to IDLE.

Once `tx_busy` becomes zero and outstanding TLPs exist, we increment the replay attempt counter.

```verilog
next_replay_num = replay_num + 2'd1;
```

We maintain a two-bit counter called `replay_num` to track successive replay attempts without acknowledgement progress.

If we have already attempted replay three times without acknowledgement progress, incrementing the counter causes rollover and we move to RECOVERY.

Otherwise, we move to REQUEST.

C. REQUEST

The primary purpose of this state is to generate a single-cycle replay request to the Replay Buffer.

```verilog
REQUEST: begin

    replay_busy = 1'b1;
    replay_req  = 1'b1;

    if (outstanding)
        next_state = ACTIVE;
    else
        next_state = IDLE;

end
```

Upon receiving `replay_req`, the Replay Buffer initializes its replay pointer and replay counter.

```verilog
replay_ptr  <= next_head;
replay_left <= count_after_release;
```

We remain in REQUEST for only one clock cycle.

If we continuously assert `replay_req`, the Replay Buffer will repeatedly initialize its replay pointer and counter, preventing sequential reads from advancing.

D. ACTIVE

In this state, the Replay Buffer begins sequentially forwarding stored TLPs towards the Physical Layer.

We monitor two signals to determine whether replay is complete.

```verilog
if (!progress && !tx_busy)
```

When `progress` becomes zero, the Replay Buffer has completed all replay reads.

However, the last TLP may still be undergoing transmission inside the Physical Layer.

Hence, we also wait for `tx_busy` to become zero.

Once both signals become zero, we know that the current retransmission operation has completed.

What happens if we receive another replay request during retransmission?

Assume we are retransmitting four TLPs and receive another NAK while retransmitting TLP 1.

Since `nak_req` could be a single-clock-cycle pulse, we need to remember this request until the current retransmission completes.

For this purpose, we maintain an internal register called `pending_replay`.

```verilog
else if (trigger_replay)
    next_pending_replay = 1'b1;
```

Once the current replay completes, we check whether another replay is required.

```verilog
if (pending_replay || trigger_replay)
    next_state = DRAIN;
else
    next_state = IDLE;
```

We then clear the pending request.

```verilog
next_pending_replay = 1'b0;
```

An advancing ACK received after a pending NAK can supersede that NAK. Our controller must account for this before initiating another replay. [studylib.net](https://studylib.net/doc/28209168/pcie-gen5-spec?utm_source=chatgpt.com)

E. RECOVERY

Assume we repeatedly retransmit outstanding TLPs without receiving any advancing acknowledgement.

Continuously retransmitting the same TLPs may be ineffective if the underlying problem is associated with the Physical Link.

PCIe maintains a two-bit replay counter to handle this scenario.

| Replay attempt | Replay counter | Operation |
|---|---|---|
| Initial | 00 | Normal operation |
| First | 01 | Replay |
| Second | 10 | Replay |
| Third | 11 | Replay |
| Fourth | 00 | Link recovery |

Whenever the replay counter rolls over from 3 to 0, we request the Physical Layer to retrain the link.

```verilog
RECOVERY: begin

    replay_busy  = 1'b1;
    recovery_req = 1'b1;

    if (recovery_done)
        next_state = outstanding ? REQUEST : IDLE;

end
```

We retain the contents of the Replay Buffer during retraining as long as the Data Link Layer state is preserved.

Once retraining completes successfully, we resume retransmission of outstanding TLPs.

Whenever an acknowledgement indicates forward progress, we reset the replay attempt counter. [studylib.net](https://studylib.net/doc/28209168/pcie-gen5-spec?utm_source=chatgpt.com)

### 4. How all three modules work together

```mermaid
flowchart TD
    A[TX ACK/NAK Handler] -->|Release Count| B[Replay Buffer]
    A -->|NAK Request| C[Replay Controller]
    A -->|NAK Request| D[Replay Timer]

    B -->|Outstanding and ACK Progress| D
    B -->|Outstanding, Progress and ACK Progress| C

    D -->|Replay Timeout| C
    C -->|Replay Request| B

    B -->|Replay TLPs| E[PHY TX Datapath]
    E -->|Transmission Complete| D
    E -->|TX Busy| C

    C -->|Recovery Request| F[LTSSM]
    F -->|Recovery Done| C

    C -->|Replay Busy| G[TX Admission Logic]

    style A fill:#F1F5F9,stroke:#64748B,color:#1E293B
    style B fill:#DBEAFE,stroke:#2563EB,color:#1E40AF
    style C fill:#DCFCE7,stroke:#16A34A,color:#166534
    style D fill:#FEF3C7,stroke:#D97706,color:#92400E
    style E fill:#EDE9FE,stroke:#7C3AED,color:#5B21B6
    style F fill:#FEE2E2,stroke:#DC2626,color:#991B1B
    style G fill:#F1F5F9,stroke:#64748B,color:#1E293B
```

### 5. Complete example of Replay Management

Assume we transmit four TLPs with sequence numbers 0, 1, 2 and 3.

We store a copy of each TLP inside the Replay Buffer.

Upon completion of transmission of TLP 0, we start the Replay Timer.

The Replay Controller remains in IDLE and allows normal operation.

Assume the receiver successfully receives TLP 0 and TLP 1. However, TLP 2 gets corrupted during transmission.

The receiver detects the error through LCRC verification and sends a NAK DLLP with sequence number 1, indicating that TLP 1 was the last successfully received in-order TLP.

The TX ACK/NAK Handler receives the NAK and generates two pieces of information.

```verilog
release_count = 2;
nak_req       = 1;
```

The Replay Buffer directly moves its release pointer by two positions, releasing TLP 0 and TLP 1.

The Replay Timer stops and clears its counter.

The Replay Controller asserts `replay_busy` and moves from IDLE to DRAIN.

If TLP 3 is still being transmitted, we wait for its transmission to complete.

Once `tx_busy` becomes zero, we increment `replay_num` and move to REQUEST.

The Replay Controller asserts `replay_req` for one clock cycle.

The Replay Buffer initializes its replay pointer to the location containing TLP 2 and loads `replay_left` with 2.

```verilog
replay_ptr  = 2;
replay_left = 2;
```

The Replay Controller moves to ACTIVE.

The Replay Buffer begins retransmitting TLP 2 followed by TLP 3.

We reuse their original sequence numbers. We also do not consume additional flow control credits for these retransmissions because receiver buffer space has already been accounted for. [studylib.net](https://studylib.net/doc/28209168/pcie-gen5-spec?utm_source=chatgpt.com)

Upon completion of retransmission of TLP 2, we restart the Replay Timer.

Once both replay reads are completed, `progress` becomes zero.

Once the Physical Layer completes transmission of TLP 3, `tx_busy` becomes zero.

Since no additional replay request exists, the Replay Controller returns to IDLE and deasserts `replay_busy`.

We can now resume accepting new TLPs, subject to credit and buffer availability.

Notice that we do not need to wait in ACTIVE until we receive an ACK. The Replay Timer continues monitoring outstanding TLPs independently.

Assume the receiver successfully receives both retransmitted TLPs and sends an ACK DLLP with sequence number 3.

The Replay Buffer releases the remaining two TLPs.

The Replay Timer stops and clears its counter.

The Replay Controller resets `replay_num` to zero.

This completes the entire replay operation.

### 6. Summary

The Replay Buffer remembers what we have transmitted.

The Replay Timer monitors how long we have been waiting for acknowledgement.

The Replay Controller decides when to retransmit, coordinates retransmission and requests link recovery when repeated replay attempts fail.

Together, these three modules ensure reliable delivery of TLPs between two directly connected PCIe devices.

One important implementation detail remains in our current simplified RTL. We need to qualify PHY transmission completion during DRAIN, correctly prioritize simultaneous acknowledgement and replay counter updates, cancel superseded pending requests, and pause the Replay Timer during link retraining before considering the integrated implementation complete.
