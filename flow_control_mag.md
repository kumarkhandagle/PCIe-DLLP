# Understanding Flow Control Management in PCIe


Assume Device B has capacity to store 4 TLPs from Device A and Device A sends four TLPs.
After reception Device B sends an ACK DLLP to ack all TLPs.

Can Device A now send the fifth TLP?

An ACK DLLP only confirms the successful reception of TLPs. Device A still needs to know whether Device B has freed enough buffer space to receive another TLP.

Once Device B processes the received TLPs and frees up buffer space, it communicates the updated credit information to Device A using an UpdateFC DLLP.

Device A can now use these credits to transmit new TLPs.

This process of keeping track of available credits and communicating updated credit information is referred to as Flow Control Management.

<img width="962" height="1744" alt="image" src="https://github.com/user-attachments/assets/343f7279-1c2c-471c-999f-3b0d618b413b" />






## What do we need to track?

Assume Device A is transmitting TLPs to Device B. To manage flow control, we need to keep track of three values.

| Value | Maintained by | Purpose |
|---|---|---|
| Allocated | Device B | Total credits offered to Device A since initialization. |
| Limit | Device A | Latest credit information received from Device B. |
| Consumed | Device A | Total credits used to transmit new TLPs since initialization. |

Device A calculates the available credits using the following expression.

**Available Credits = Limit − Consumed**

Let us understand this with a simple example.

Assume Device B initially offers four header credits to Device A.

| Operation | Allocated | Limit | Consumed | Available |
|---|---:|---:|---:|---:|
| Initialization | 4 | 4 | 0 | 4 |
| A sends TLP 1 | 4 | 4 | 1 | 3 |
| A sends TLP 2 | 4 | 4 | 2 | 2 |
| B releases two credits | 6 | 4 | 2 | 2 |
| A receives UpdateFC | 6 | 6 | 2 | 4 |

One question that may arise here is why Device B advertises six credits when it has buffer space for only four headers.

This is because Device B maintains a cumulative count of credits.

Initial credits = 4  
Released credits = 2  
Allocated credits = 4 + 2 = 6

Device B communicates this value to Device A using an UpdateFC DLLP.

Device A replaces its previous limit with the newly received value and calculates the available credits again.

Available credits = 6 − 2 = 4

Device A can now transmit four more TLPs, assuming sufficient data credits are available.

<img width="1142" height="1422" alt="image" src="https://github.com/user-attachments/assets/9b221631-38a5-46b4-8d0e-b13ffedc65ca" />






## How many credits does a TLP require?

In PCIe, we have three categories of TLPs. Each category maintains separate header and data credits.

| TLP Category | Header Credits | Data Credits | Example |
|---|---|---|---|
| Posted | PH | PD | Memory Write |
| Non-Posted | NPH | NPD | Memory Read Request |
| Completion | CplH | CplD | Completion with Data |

Hence, we need to maintain six independent credit counters.

To determine the number of credits required to transmit a TLP, we follow two simple rules.

- Each new TLP requires one header credit.
- Each data credit supports up to 16 bytes of payload.

Let us consider a few examples.

| TLP | Header Credits Required | Data Credits Required |
|---|---|---|
| Memory Write of 4 bytes | 1 PH | 1 PD |
| Memory Write of 20 bytes | 1 PH | 2 PD |
| Memory Write of 64 bytes | 1 PH | 4 PD |
| Memory Read of 64 bytes | 1 NPH | 0 NPD |
| Completion with 64 bytes of data | 1 CplH | 4 CplD |

One question that may arise here is why a Memory Read Request of 64 bytes requires zero data credits.

When we send a Memory Read Request, we are requesting the other device to return 64 bytes of data. The request itself does not carry any payload. Hence, it requires only one Non-Posted header credit.

The other device returns the requested data using a Completion with Data TLP, which requires one Completion header credit and four Completion data credits, assuming all 64 bytes are returned in a single TLP.

Similarly, when we transmit a Memory Write TLP carrying 64 bytes of data, we require:

- Header credits = 1
- Data credits = 64 / 16 = 4
- Sequence numbers = 1

**Multiple data credits can be consumed by a single TLP.**

