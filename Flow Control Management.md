# Understanding Flow Control Management in PCIe

Assume Device B has capacity to store 4 TLPs from Device A and Device A sends four TLPs.

After reception Device B sends an ACK DLLP to ack all TLPs.

**Can Device A now send the fifth TLP?**

An ACK DLLP only confirms the successful reception of TLPs. Device A still needs to know whether Device B has freed enough buffer space to receive another TLP.

Once Device B processes the received TLPs and frees up buffer space, it communicates the updated credit information to Device A using an UpdateFC DLLP.

Device A can now use these credits to transmit new TLPs.

This process of keeping track of available credits and communicating updated credit information is referred to as Flow Control Management.

<p align="center">
  <img width="441" alt="image" src="https://github.com/user-attachments/assets/343f7279-1c2c-471c-999f-3b0d618b413b" />
</p>

## What do we need to track?

Assume Device A is transmitting TLPs to Device B. To manage flow control, we need to keep track of three values.

| Value         | Maintained by | Purpose                                                       |
| ------------- | ------------- | ------------------------------------------------------------- |
| **Allocated** | Device B      | Total credits offered to Device A since initialization.       |
| **Limit**     | Device A      | Latest credit information received from Device B.             |
| **Consumed**  | Device A      | Total credits used to transmit new TLPs since initialization. |

Device A calculates the available credits using the following expression.

> **Available Credits = Limit − Consumed**

Let us understand this with a simple example.

Assume Device B initially offers four header credits to Device A.

| Operation              | Allocated | Limit | Consumed | Available |
| ---------------------- | --------: | ----: | -------: | --------: |
| Initialization         |         4 |     4 |        0 |         4 |
| A sends TLP 1          |         4 |     4 |        1 |         3 |
| A sends TLP 2          |         4 |     4 |        2 |         2 |
| B releases two credits |         6 |     4 |        2 |         2 |
| A receives UpdateFC    |         6 |     6 |        2 |         4 |

*One question that may arise here is why Device B advertises six credits when it has buffer space for only four headers.*

This is because Device B maintains a cumulative count of credits.

> Initial credits = 4  
> Released credits = 2  
> Allocated credits = 4 + 2 = 6

Device B communicates this value to Device A using an UpdateFC DLLP.

Device A replaces its previous limit with the newly received value and calculates the available credits again.

> **Available credits = 6 − 2 = 4**

Device A can now transmit four more TLPs, assuming sufficient data credits are available.

<p align="center">
  <img width="642" alt="image" src="https://github.com/user-attachments/assets/9b221631-38a5-46b4-8d0e-b13ffedc65ca" />
</p>

## How many credits does a TLP require?

In PCIe, we have three categories of TLPs. Each category maintains separate header and data credits.

| TLP Category   | Header Credits | Data Credits | Example              |
| -------------- | -------------- | ------------ | -------------------- |
| **Posted**     | PH             | PD           | Memory Write         |
| **Non-Posted** | NPH            | NPD          | Memory Read Request  |
| **Completion** | CplH           | CplD         | Completion with Data |

Hence, we need to maintain six independent credit counters.

To determine the number of credits required to transmit a TLP, we follow two simple rules.

- Each new TLP requires one header credit.
- Each data credit supports up to 16 bytes of payload.

Let us consider a few examples.

| TLP                              | Header Credits Required | Data Credits Required |
| -------------------------------- | ----------------------- | --------------------- |
| Memory Write of 4 bytes          | 1 PH                    | 1 PD                  |
| Memory Write of 20 bytes         | 1 PH                    | 2 PD                  |
| Memory Write of 64 bytes         | 1 PH                    | 4 PD                  |
| Memory Read of 64 bytes          | 1 NPH                   | 0 NPD                 |
| Completion with 64 bytes of data | 1 CplH                  | 4 CplD                |

*One question that may arise here is why a Memory Read Request of 64 bytes requires zero data credits.*

When we send a Memory Read Request, we are requesting the other device to return 64 bytes of data. The request itself does not carry any payload. Hence, it requires only one Non-Posted header credit.

The other device returns the requested data using a Completion with Data TLP, which requires one Completion header credit and four Completion data credits, assuming all 64 bytes are returned in a single TLP.

Similarly, when we transmit a Memory Write TLP carrying 64 bytes of data, we require:

- Header credits = 1
- Data credits = 64 / 16 = 4
- Sequence numbers = 1

> **Multiple data credits can be consumed by a single TLP.**

## RX Side Flow Control Management

<p align="center">
  <img width="920" alt="mermaid-diagram (12)" src="https://github.com/user-attachments/assets/a4054914-40e8-473b-92fb-8c63ea8c534c" />
</p>

### Overview of RX-Side Flow Control Management

During Flow Control Initialization, we communicate our initial receive buffer capacity to the other device. Based on this information, the other device starts transmitting TLPs to us.

Whenever we receive a TLP, it occupies some space in our receive buffer. Once the Transaction Layer processes the received TLP and frees up buffer space, it communicates the released header and data credits to the **RX Credit Manager**.

The **RX Credit Manager** maintains six credit counters corresponding to Posted, Non-Posted and Completion traffic. Whenever it receives released credits from the Transaction Layer, it increments the corresponding counters.

The **UpdateFC Controller** periodically captures these six credit counters and generates three types of DLLPs.

- `UpdateFC_P` for Posted credits.
- `UpdateFC_NP` for Non-Posted credits.
- `UpdateFC_Cpl` for Completion credits.

These DLLPs are forwarded to the **Flow Control TX MUX**.

Since both Flow Control Initialization and Flow Control Management need to transmit DLLPs, we use a multiplexer to select between them.

During initialization, the multiplexer selects InitFC DLLPs. Once initialization is complete, it selects UpdateFC DLLPs.

The selected DLLP is forwarded to the DLLP Transmitter for transmission to the other device.

Upon receiving an UpdateFC DLLP, the other device updates its credit limits, recalculates the available credits and determines whether it can transmit new TLPs.

This process continues throughout normal operation to ensure that the other device does not transmit more TLPs than our receive buffer can accommodate.

<p align="center">
  <img width="920" alt="image" src="https://github.com/user-attachments/assets/8e589693-33f4-424c-83e9-ca2049c0873c" />
</p>

Whenever we receive a TLP, we store it in the receive buffer. Once the Transaction Layer processes the TLP, the corresponding buffer space is freed.

The **RX Credit Manager** then updates the allocated credit counters based on the released buffer space.

The **UpdateFC Controller** detects the change in allocated credits and triggers the transmission of an UpdateFC DLLP to the other device.

We also periodically transmit UpdateFC DLLPs even if the allocated credits have not changed for a long time. This ensures that the other device receives the latest credit information even if a previously transmitted UpdateFC DLLP was lost or corrupted.

Finally, since InitFC DLLPs are generated by the Flow Control Initialization module and UpdateFC DLLPs are generated by the **UpdateFC Controller**, we use a multiplexer to select between them before forwarding the selected DLLP for transmission.

<p align="center">
  <img width="920" alt="PCIe_RX_Credit_Flow_Control" src="https://github.com/user-attachments/assets/4e219515-cfe3-43ec-8c3f-54770383c6e5" />
</p>

## Flow Control Management TX Side

<details>
<summary>Understanding Flow Control Management in PCIe</summary>

Assume Device B has capacity to store 4 TLPs from Device A and Device A sends four TLPs.

After reception Device B sends an ACK DLLP to ack all TLPs.

**Can Device A now send the fifth TLP?**

An ACK DLLP only confirms the successful reception of TLPs. Device A still needs to know whether Device B has freed enough buffer space to receive another TLP.

Once Device B processes the received TLPs and frees up buffer space, it communicates the updated credit information to Device A using an UpdateFC DLLP.

Device A can now use these credits to transmit new TLPs.

This process of keeping track of available credits and communicating updated credit information is referred to as Flow Control Management.

<p align="center">
  <img width="441" alt="image" src="https://github.com/user-attachments/assets/343f7279-1c2c-471c-999f-3b0d618b413b" />
</p>

### What do we need to track?

Assume Device A is transmitting TLPs to Device B. To manage flow control, we need to keep track of three values.

| Value         | Maintained by | Purpose                                                       |
| ------------- | ------------- | ------------------------------------------------------------- |
| **Allocated** | Device B      | Total credits offered to Device A since initialization.       |
| **Limit**     | Device A      | Latest credit information received from Device B.             |
| **Consumed**  | Device A      | Total credits used to transmit new TLPs since initialization. |

Device A calculates the available credits using the following expression.

> **Available Credits = Limit − Consumed**

Let us understand this with a simple example.

Assume Device B initially offers four header credits to Device A.

| Operation              | Allocated | Limit | Consumed | Available |
| ---------------------- | --------: | ----: | -------: | --------: |
| Initialization         |         4 |     4 |        0 |         4 |
| A sends TLP 1          |         4 |     4 |        1 |         3 |
| A sends TLP 2          |         4 |     4 |        2 |         2 |
| B releases two credits |         6 |     4 |        2 |         2 |
| A receives UpdateFC    |         6 |     6 |        2 |         4 |

*One question that may arise here is why Device B advertises six credits when it has buffer space for only four headers.*

This is because Device B maintains a cumulative count of credits.

> Initial credits = 4  
> Released credits = 2  
> Allocated credits = 4 + 2 = 6

Device B communicates this value to Device A using an UpdateFC DLLP.

Device A replaces its previous limit with the newly received value and calculates the available credits again.

> **Available credits = 6 − 2 = 4**

Device A can now transmit four more TLPs, assuming sufficient data credits are available.

<p align="center">
  <img width="642" alt="image" src="https://github.com/user-attachments/assets/9b221631-38a5-46b4-8d0e-b13ffedc65ca" />
</p>

### How many credits does a TLP require?

In PCIe, we have three categories of TLPs. Each category maintains separate header and data credits.

| TLP Category   | Header Credits | Data Credits | Example              |
| -------------- | -------------- | ------------ | -------------------- |
| **Posted**     | PH             | PD           | Memory Write         |
| **Non-Posted** | NPH            | NPD          | Memory Read Request  |
| **Completion** | CplH           | CplD         | Completion with Data |

Hence, we need to maintain six independent credit counters.

To determine the number of credits required to transmit a TLP, we follow two simple rules.

- Each new TLP requires one header credit.
- Each data credit supports up to 16 bytes of payload.

Let us consider a few examples.

| TLP                              | Header Credits Required | Data Credits Required |
| -------------------------------- | ----------------------- | --------------------- |
| Memory Write of 4 bytes          | 1 PH                    | 1 PD                  |
| Memory Write of 20 bytes         | 1 PH                    | 2 PD                  |
| Memory Write of 64 bytes         | 1 PH                    | 4 PD                  |
| Memory Read of 64 bytes          | 1 NPH                   | 0 NPD                 |
| Completion with 64 bytes of data | 1 CplH                  | 4 CplD                |

*One question that may arise here is why a Memory Read Request of 64 bytes requires zero data credits.*

When we send a Memory Read Request, we are requesting the other device to return 64 bytes of data. The request itself does not carry any payload. Hence, it requires only one Non-Posted header credit.

The other device returns the requested data using a Completion with Data TLP, which requires one Completion header credit and four Completion data credits, assuming all 64 bytes are returned in a single TLP.

Similarly, when we transmit a Memory Write TLP carrying 64 bytes of data, we require:

- Header credits = 1
- Data credits = 64 / 16 = 4
- Sequence numbers = 1

> **Multiple data credits can be consumed by a single TLP.**

### RX Side Flow Control Management

<p align="center">
  <img width="920" alt="mermaid-diagram (12)" src="https://github.com/user-attachments/assets/a4054914-40e8-473b-92fb-8c63ea8c534c" />
</p>

#### Overview of RX-Side Flow Control Management

During Flow Control Initialization, we communicate our initial receive buffer capacity to the other device. Based on this information, the other device starts transmitting TLPs to us.

Whenever we receive a TLP, it occupies some space in our receive buffer. Once the Transaction Layer processes the received TLP and frees up buffer space, it communicates the released header and data credits to the **RX Credit Manager**.

The **RX Credit Manager** maintains six credit counters corresponding to Posted, Non-Posted and Completion traffic. Whenever it receives released credits from the Transaction Layer, it increments the corresponding counters.

The **UpdateFC Controller** periodically captures these six credit counters and generates three types of DLLPs.

- `UpdateFC_P` for Posted credits.
- `UpdateFC_NP` for Non-Posted credits.
- `UpdateFC_Cpl` for Completion credits.

These DLLPs are forwarded to the **Flow Control TX MUX**.

Since both Flow Control Initialization and Flow Control Management need to transmit DLLPs, we use a multiplexer to select between them.

During initialization, the multiplexer selects InitFC DLLPs. Once initialization is complete, it selects UpdateFC DLLPs.

The selected DLLP is forwarded to the DLLP Transmitter for transmission to the other device.

Upon receiving an UpdateFC DLLP, the other device updates its credit limits, recalculates the available credits and determines whether it can transmit new TLPs.

This process continues throughout normal operation to ensure that the other device does not transmit more TLPs than our receive buffer can accommodate.

<p align="center">
  <img width="920" alt="image" src="https://github.com/user-attachments/assets/8e589693-33f4-424c-83e9-ca2049c0873c" />
</p>

Whenever we receive a TLP, we store it in the receive buffer. Once the Transaction Layer processes the TLP, the corresponding buffer space is freed.

The **RX Credit Manager** then updates the allocated credit counters based on the released buffer space.

The **UpdateFC Controller** detects the change in allocated credits and triggers the transmission of an UpdateFC DLLP to the other device.

We also periodically transmit UpdateFC DLLPs even if the allocated credits have not changed for a long time. This ensures that the other device receives the latest credit information even if a previously transmitted UpdateFC DLLP was lost or corrupted.

Finally, since InitFC DLLPs are generated by the Flow Control Initialization module and UpdateFC DLLPs are generated by the **UpdateFC Controller**, we use a multiplexer to select between them before forwarding the selected DLLP for transmission.

<p align="center">
  <img width="920" alt="PCIe_RX_Credit_Flow_Control" src="https://github.com/user-attachments/assets/4e219515-cfe3-43ec-8c3f-54770383c6e5" />
</p>


<img width="2840" height="1280" alt="PCIe_TX_Credit_Flow_Control" src="https://github.com/user-attachments/assets/c010059c-f23f-4396-9ba6-1bdfc0c9d3a9" />


### TX Credit Manager

The role of the **TX Credit Manager** is to update the respective header and data credit consumption counters whenever the downstream logic accepts a new TLP for transmission to the other device.

Based on the TLP category and payload size, the **TX Credit Manager** increments the corresponding consumed credit counters.

For example, when a Memory Write TLP carrying 64 bytes of data is accepted for transmission:

- Posted Header Consumed increases by 1.
- Posted Data Consumed increases by 4.

The updated consumed credit counters are then used by the **TX Flow Control Checker** to calculate the remaining available credits.

> **Available Credits = Credit Limit − Consumed Credits**

During Flow Control Initialization, we receive InitFC1 and InitFC2 DLLPs from the other device. The **RX FC Update** module stores the initial credit limits advertised by the other device and updates them whenever we receive an UpdateFC DLLP.

The **TX Credit Manager** keeps track of the credits consumed by previously transmitted TLPs.

Both the credit limits and consumed credits are forwarded to the **TX FC Checker**.

Whenever we receive a new TLP from the Transaction Layer, the **TX FC Checker** determines whether we have sufficient header and data credits to transmit the TLP.

For this purpose, we calculate the remaining credits after accounting for the new TLP.

> **Remaining Credits = Credit Limit − (Consumed Credits + Required Credits)**

Since we are using circular counters, we ensure that the calculated difference is less than or equal to half of the respective counter range.

- Header credits — 128 for an 8-bit counter.
- Data credits — 2048 for a 12-bit counter.

Once both credit checks pass and initialization is complete, we assert `tlp_allowed`.

The handshake logic then forwards the TLP to the downstream logic and waits until it is accepted.

Once the downstream logic accepts the TLP, `tlp_accepted` is asserted. This signal is used by the **TX Credit Manager** to increment the corresponding consumed credit counters.

This completes one cycle of TX-side Flow Control Management.
