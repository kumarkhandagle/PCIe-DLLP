
//======================================================
// PCIe Gen1 / Gen2 Receiver Credit Manager
// Virtual Channel : VC0
//======================================================

module pcie_rx_credit_mgr #(

    parameter [7:0]  PH   = 8'd8,
    parameter [11:0] PD   = 12'd32,

    parameter [7:0]  NPH  = 8'd4,
    parameter [11:0] NPD  = 12'd4,

    parameter [7:0]  CPLH = 8'd0,
    parameter [11:0] CPLD = 12'd0

)(

    input  wire        clk,
    input  wire        rst_n,
    input  wire        dl_enable,

    // Credits released by Transaction Layer
    input  wire        release_valid,
    input  wire [1:0]  release_type,
    input  wire [7:0]  release_hdr,
    input  wire [11:0] release_data,

    // Cumulative Posted Credits
    output reg  [7:0]  rx_ph_allocated,
    output reg  [11:0] rx_pd_allocated,

    // Cumulative Non-Posted Credits
    output reg  [7:0]  rx_nph_allocated,
    output reg  [11:0] rx_npd_allocated,

    // Cumulative Completion Credits
    output reg  [7:0]  rx_cplh_allocated,
    output reg  [11:0] rx_cpld_allocated

);

    //==================================================
    // TLP Credit Categories
    //==================================================

    localparam [1:0] POSTED     = 2'b00;
    localparam [1:0] NON_POSTED = 2'b01;
    localparam [1:0] COMPLETION = 2'b10;


    //==================================================
    // Infinite Credit Detection
    //==================================================

    localparam PH_INFINITE   = (PH   == 8'd0);
    localparam PD_INFINITE   = (PD   == 12'd0);

    localparam NPH_INFINITE  = (NPH  == 8'd0);
    localparam NPD_INFINITE  = (NPD  == 12'd0);

    localparam CPLH_INFINITE = (CPLH == 8'd0);
    localparam CPLD_INFINITE = (CPLD == 12'd0);


    //==================================================
    // Cumulative Credit Allocation
    //==================================================

    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
        begin
            rx_ph_allocated   <= PH;
            rx_pd_allocated   <= PD;

            rx_nph_allocated  <= NPH;
            rx_npd_allocated  <= NPD;

            rx_cplh_allocated <= CPLH;
            rx_cpld_allocated <= CPLD;
        end

        else if (!dl_enable)
        begin
            rx_ph_allocated   <= PH;
            rx_pd_allocated   <= PD;

            rx_nph_allocated  <= NPH;
            rx_npd_allocated  <= NPD;

            rx_cplh_allocated <= CPLH;
            rx_cpld_allocated <= CPLD;
        end

        else if (release_valid)
        begin
            case (release_type)

                //======================================
                // Posted Credit Allocation
                //======================================

                POSTED:
                begin
                    if (!PH_INFINITE)
                        rx_ph_allocated <= rx_ph_allocated +
                                           release_hdr;

                    if (!PD_INFINITE)
                        rx_pd_allocated <= rx_pd_allocated +
                                           release_data;
                end


                //======================================
                // Non-Posted Credit Allocation
                //======================================

                NON_POSTED:
                begin
                    if (!NPH_INFINITE)
                        rx_nph_allocated <= rx_nph_allocated +
                                            release_hdr;

                    if (!NPD_INFINITE)
                        rx_npd_allocated <= rx_npd_allocated +
                                            release_data;
                end


                //======================================
                // Completion Credit Allocation
                //======================================

                COMPLETION:
                begin
                    if (!CPLH_INFINITE)
                        rx_cplh_allocated <= rx_cplh_allocated +
                                             release_hdr;

                    if (!CPLD_INFINITE)
                        rx_cpld_allocated <= rx_cpld_allocated +
                                             release_data;
                end

                default: ;

            endcase
        end
    end

endmodule
