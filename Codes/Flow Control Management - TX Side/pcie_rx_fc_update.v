
//======================================================
// PCIe Gen1 / Gen2 Flow Control Update Receiver
// Virtual Channel : VC0
//======================================================

module pcie_rx_fc_update (

    input  wire        clk,
    input  wire        rst_n,
    input  wire        dl_enable,
    input  wire        fi1,

    // Initial Credits Received from Link Partner
    input  wire [7:0]  rx_fc_ph,
    input  wire [11:0] rx_fc_pd,

    input  wire [7:0]  rx_fc_nph,
    input  wire [11:0] rx_fc_npd,

    input  wire [7:0]  rx_fc_cplh,
    input  wire [11:0] rx_fc_cpld,

    // Received DLLP
    input  wire [31:0] rx_dllp,
    input  wire        rx_dllp_valid,

    // Cumulative Credit Limits
    output reg  [7:0]  ph_limit,
    output reg  [11:0] pd_limit,

    output reg  [7:0]  nph_limit,
    output reg  [11:0] npd_limit,

    output reg  [7:0]  cplh_limit,
    output reg  [11:0] cpld_limit,

    // Infinite Credit Status
    output reg         ph_infinite,
    output reg         pd_infinite,

    output reg         nph_infinite,
    output reg         npd_infinite,

    output reg         cplh_infinite,
    output reg         cpld_infinite,

    // Initial Credit Loading Status
    output reg         credits_initialized

);

    `include "pcie_datalink_defs.vh"


    //==================================================
    // Internal Signals
    //==================================================

    wire [7:0]  rx_type;
    wire [7:0]  rx_hdr_fc;
    wire [11:0] rx_data_fc;

    wire load_initial_credits;


    //==================================================
    // DLLP Decoding
    //==================================================

    assign rx_type    = get_dllp_type(rx_dllp);
    assign rx_hdr_fc  = get_hdr_fc(rx_dllp);
    assign rx_data_fc = get_data_fc(rx_dllp);


    //==================================================
    // Initial Credit Loading Request
    //==================================================

    assign load_initial_credits = fi1 &&
                                  !credits_initialized;


    //==================================================
    // Initial Credit Loading Status
    //==================================================

    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
            credits_initialized <= 1'b0;

        else if (!dl_enable)
            credits_initialized <= 1'b0;

        else if (load_initial_credits)
            credits_initialized <= 1'b1;
    end


    //==================================================
    // Capture Infinite Credit Status
    //==================================================

    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
        begin
            ph_infinite   <= 1'b0;
            pd_infinite   <= 1'b0;

            nph_infinite  <= 1'b0;
            npd_infinite  <= 1'b0;

            cplh_infinite <= 1'b0;
            cpld_infinite <= 1'b0;
        end

        else if (!dl_enable)
        begin
            ph_infinite   <= 1'b0;
            pd_infinite   <= 1'b0;

            nph_infinite  <= 1'b0;
            npd_infinite  <= 1'b0;

            cplh_infinite <= 1'b0;
            cpld_infinite <= 1'b0;
        end

        else if (load_initial_credits)
        begin
            ph_infinite   <= (rx_fc_ph   == 8'd0);
            pd_infinite   <= (rx_fc_pd   == 12'd0);

            nph_infinite  <= (rx_fc_nph  == 8'd0);
            npd_infinite  <= (rx_fc_npd  == 12'd0);

            cplh_infinite <= (rx_fc_cplh == 8'd0);
            cpld_infinite <= (rx_fc_cpld == 12'd0);
        end
    end


    //==================================================
    // Cumulative Credit Limit Management
    //==================================================

    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
        begin
            ph_limit   <= 8'd0;
            pd_limit   <= 12'd0;

            nph_limit  <= 8'd0;
            npd_limit  <= 12'd0;

            cplh_limit <= 8'd0;
            cpld_limit <= 12'd0;
        end

        else if (!dl_enable)
        begin
            ph_limit   <= 8'd0;
            pd_limit   <= 12'd0;

            nph_limit  <= 8'd0;
            npd_limit  <= 12'd0;

            cplh_limit <= 8'd0;
            cpld_limit <= 12'd0;
        end

        else
        begin

            //==========================================
            // Load Remote Initial Credits Once
            //==========================================

            if (load_initial_credits)
            begin
                ph_limit   <= rx_fc_ph;
                pd_limit   <= rx_fc_pd;

                nph_limit  <= rx_fc_nph;
                npd_limit  <= rx_fc_npd;

                cplh_limit <= rx_fc_cplh;
                cpld_limit <= rx_fc_cpld;
            end


            //==========================================
            // Process Received UpdateFC DLLPs
            //==========================================

            if ((credits_initialized || load_initial_credits) &&
                rx_dllp_valid)
            begin
                case (rx_type)

                    UpdateFC_P:
                    begin
                        if (load_initial_credits ?
                            (rx_fc_ph != 8'd0) : !ph_infinite)
                            ph_limit <= rx_hdr_fc;

                        if (load_initial_credits ?
                            (rx_fc_pd != 12'd0) : !pd_infinite)
                            pd_limit <= rx_data_fc;
                    end

                    UpdateFC_NP:
                    begin
                        if (load_initial_credits ?
                            (rx_fc_nph != 8'd0) : !nph_infinite)
                            nph_limit <= rx_hdr_fc;

                        if (load_initial_credits ?
                            (rx_fc_npd != 12'd0) : !npd_infinite)
                            npd_limit <= rx_data_fc;
                    end

                    UpdateFC_Cpl:
                    begin
                        if (load_initial_credits ?
                            (rx_fc_cplh != 8'd0) : !cplh_infinite)
                            cplh_limit <= rx_hdr_fc;

                        if (load_initial_credits ?
                            (rx_fc_cpld != 12'd0) : !cpld_infinite)
                            cpld_limit <= rx_data_fc;
                    end

                    default: ;

                endcase
            end
        end
    end

endmodule
