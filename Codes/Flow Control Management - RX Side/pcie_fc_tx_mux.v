
//======================================================
// PCIe Gen1 / Gen2 Flow Control TX Multiplexer
// Virtual Channel : VC0
//======================================================

module pcie_fc_tx_mux (

    input  wire        dl_enable,
    input  wire        fc_init_done,

    // Flow Control Initialization DLLP
    input  wire [31:0] init_dllp,
    input  wire        init_dllp_valid,
    output reg         init_dllp_ready,

    // Flow Control Update DLLP
    input  wire [31:0] update_dllp,
    input  wire        update_dllp_valid,
    output reg         update_dllp_ready,

    // Output DLLP Interface
    output reg  [31:0] tx_dllp,
    output reg         tx_dllp_valid,
    input  wire        tx_dllp_ready

);

    //==================================================
    // Flow Control DLLP Selection
    //==================================================

    always @(*)
    begin
        tx_dllp           = 32'd0;
        tx_dllp_valid     = 1'b0;

        init_dllp_ready   = 1'b0;
        update_dllp_ready = 1'b0;

        if (dl_enable)
        begin

            //==========================================
            // Flow Control Initialization
            //==========================================

            if (!fc_init_done)
            begin
                tx_dllp         = init_dllp;
                tx_dllp_valid   = init_dllp_valid;
                init_dllp_ready = tx_dllp_ready;
            end

            //==========================================
            // Flow Control Management
            //==========================================

            else
            begin
                tx_dllp           = update_dllp;
                tx_dllp_valid     = update_dllp_valid;
                update_dllp_ready = tx_dllp_ready;
            end

        end
    end

endmodule
