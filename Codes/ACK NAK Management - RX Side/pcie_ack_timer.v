`timescale 1ns/1ps

module pcie_ack_timer #(
    parameter integer ACK_LATENCY_CYCLES = 8
)(
    input  wire clk,
    input  wire rst_n,
    input  wire dl_enable,
    input  wire accept_tlp,
    input  wire ack_nak_scheduled,

    output wire ack_due
);

    // 13-bit countdown timer
    reg [12:0] remaining;
    reg        running;

    // ACK timer expiration
    assign ack_due = rst_n && dl_enable &&
                     running && (remaining == 13'd0);

    always @(posedge clk or negedge rst_n) begin

        // Reset timer
        if (!rst_n) begin
            running   <= 1'b0;
            remaining <= 13'd0;
        end

        // Stop timer when ACK or NAK is scheduled
        else if (!dl_enable || ack_nak_scheduled) begin
            running   <= 1'b0;
            remaining <= 13'd0;
        end

        // Start timer on first accepted TLP
        else if (!running && accept_tlp) begin
            running   <= 1'b1;
            remaining <= ACK_LATENCY_CYCLES - 1;
        end

        // Decrement timer
        else if (running && remaining != 13'd0) begin
            remaining <= remaining - 13'd1;
        end

    end

endmodule