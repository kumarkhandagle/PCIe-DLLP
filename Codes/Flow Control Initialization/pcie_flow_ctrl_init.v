
//======================================================
// PCIe Gen1 / Gen2 Flow Control Initialization
// Virtual Channel : VC0
//======================================================

module pcie_flow_ctrl_init #(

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

    // Received DLLP
    input  wire [31:0] rx_dllp,
    input  wire        rx_dllp_valid,

    // Received TLP
    input  wire        rx_tlp_valid,

    // Transmit DLLP
    output reg  [31:0] tx_dllp,
    output reg         tx_dllp_valid,
    input  wire        tx_dllp_ready,

    // Initial Credits Received from Link Partner
    output reg  [7:0]  rx_fc_ph,
    output reg  [11:0] rx_fc_pd,

    output reg  [7:0]  rx_fc_nph,
    output reg  [11:0] rx_fc_npd,

    output reg  [7:0]  rx_fc_cplh,
    output reg  [11:0] rx_fc_cpld,

    // Initialization Status
    output wire        fi1,
    output reg         fi2,
    output wire        fc_init_done

);

    `include "pcie_datalink_defs.vh"

    //==================================================
    // State Definitions
    //==================================================

    localparam [2:0] IDLE         = 3'd0;
    localparam [2:0] FC_INIT1_P   = 3'd1;
    localparam [2:0] FC_INIT1_NP  = 3'd2;
    localparam [2:0] FC_INIT1_CPL = 3'd3;
    localparam [2:0] FC_INIT2_P   = 3'd4;
    localparam [2:0] FC_INIT2_NP  = 3'd5;
    localparam [2:0] FC_INIT2_CPL = 3'd6;
    localparam [2:0] FC_COMPLETE = 3'd7;

    reg [2:0] state, next_state;


    //==================================================
    // Internal Signals
    //==================================================

    reg rx_p;
    reg rx_np;
    reg rx_cpl;

    wire [7:0]  rx_type;
    wire [7:0]  rx_hdr_fc;
    wire [11:0] rx_data_fc;

    wire fc_init1;
    wire fc_init2;

    wire rx_initfc2;
    wire rx_updatefc;

    wire tx_done;


    //==================================================
    // DLLP Decoding
    //==================================================

    assign rx_type    = get_dllp_type(rx_dllp);
    assign rx_hdr_fc  = get_hdr_fc(rx_dllp);
    assign rx_data_fc = get_data_fc(rx_dllp);
  
  



    assign rx_updatefc = rx_dllp_valid &&
                         ((rx_type == UpdateFC_P)  ||
                          (rx_type == UpdateFC_NP) ||
                          (rx_type == UpdateFC_Cpl));


    //==================================================
    // Initialization Phase Detection
    //==================================================

    assign fc_init1 = (state == FC_INIT1_P)  ||
                      (state == FC_INIT1_NP) ||
                      (state == FC_INIT1_CPL);

    assign fc_init2 = (state == FC_INIT2_P)  ||
                      (state == FC_INIT2_NP) ||
                      (state == FC_INIT2_CPL);


    //==================================================
    // Initialization Status
    //==================================================

    assign fi1 = rx_p && rx_np && rx_cpl;

    assign fc_init_done = (state == FC_COMPLETE) &&
                          dl_enable;




    //==================================================
    // Capture Link Partner Initial Credits
    //==================================================

    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
        begin
            rx_p   <= 1'b0;
            rx_np  <= 1'b0;
            rx_cpl <= 1'b0;

            rx_fc_ph   <= 8'd0;
            rx_fc_pd   <= 12'd0;

            rx_fc_nph  <= 8'd0;
            rx_fc_npd  <= 12'd0;

            rx_fc_cplh <= 8'd0;
            rx_fc_cpld <= 12'd0;
        end

        else if (!dl_enable)
        begin
            rx_p   <= 1'b0;
            rx_np  <= 1'b0;
            rx_cpl <= 1'b0;

            rx_fc_ph   <= 8'd0;
            rx_fc_pd   <= 12'd0;

            rx_fc_nph  <= 8'd0;
            rx_fc_npd  <= 12'd0;

            rx_fc_cplh <= 8'd0;
            rx_fc_cpld <= 12'd0;
        end

        else if ((fc_init1 || (state == IDLE)) &&
                 rx_dllp_valid)
        begin
            case (rx_type)

                // Posted Credits

                InitFC1_P, InitFC2_P:
                begin
                    rx_fc_ph <= rx_hdr_fc;
                    rx_fc_pd <= rx_data_fc;
                    rx_p     <= 1'b1;
                end

                // Non-Posted Credits

                InitFC1_NP, InitFC2_NP:
                begin
                    rx_fc_nph <= rx_hdr_fc;
                    rx_fc_npd <= rx_data_fc;
                    rx_np     <= 1'b1;
                end

                // Completion Credits

                InitFC1_Cpl, InitFC2_Cpl:
                begin
                    rx_fc_cplh <= rx_hdr_fc;
                    rx_fc_cpld <= rx_data_fc;
                    rx_cpl     <= 1'b1;
                end

                default: ;

            endcase
        end
    end


  
      assign rx_initfc2 = rx_dllp_valid &&
                        ((rx_type == InitFC2_P)  ||
                         (rx_type == InitFC2_NP) ||
                         (rx_type == InitFC2_Cpl));
  
  
    //==================================================
    // FI2 Generation
    //==================================================

    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
        begin
            fi2 <= 1'b0;
        end

        else if (!dl_enable)
        begin
            fi2 <= 1'b0;
        end

        else if (fc_init2)
        begin
            // Confirm Link Partner Initialization

            if (rx_initfc2  ||
                rx_updatefc ||
                rx_tlp_valid)
            begin
                fi2 <= 1'b1;
            end
        end
    end


  
  
  
    //==================================================
    // State Register - Sequential Logic
    //==================================================

    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
            state <= IDLE;

        else if (!dl_enable)
            state <= IDLE;

        else
            state <= next_state;
    end

    //==================================================
    // DLLP Transmission Handshake
    //==================================================

    assign tx_done = tx_dllp_valid && tx_dllp_ready;

  
    //==================================================
    // Next State Decoder - Combinational Logic
    //==================================================

    always @(*)
    begin
        next_state = state;

        case (state)

            //==========================================
            // IDLE
            //==========================================

            IDLE:
            begin
                if (dl_enable)
                    next_state = FC_INIT1_P;
            end


            //==========================================
            // FC_INIT1
            //==========================================

            FC_INIT1_P:
            begin
                if (tx_done)
                    next_state = FC_INIT1_NP;
            end

            FC_INIT1_NP:
            begin
                if (tx_done)
                    next_state = FC_INIT1_CPL;
            end

            FC_INIT1_CPL:
            begin
                if (tx_done)
                begin
                    if (fi1)
                        next_state = FC_INIT2_P;
                    else
                        next_state = FC_INIT1_P;
                end
            end


            //==========================================
            // FC_INIT2
            //==========================================

            FC_INIT2_P:
            begin
                if (tx_done)
                    next_state = FC_INIT2_NP;
            end

            FC_INIT2_NP:
            begin
                if (tx_done)
                    next_state = FC_INIT2_CPL;
            end

            FC_INIT2_CPL:
            begin
                if (tx_done)
                begin
                    if (fi2)
                        next_state = FC_COMPLETE;
                    else
                        next_state = FC_INIT2_P;
                end
            end


            //==========================================
            // Initialization Complete
            //==========================================

            FC_COMPLETE:
            begin
                next_state = FC_COMPLETE;
            end

            default:
            begin
                next_state = IDLE;
            end

        endcase
    end


    //==================================================
    // DLLP Generation
    //==================================================

    always @(*)
    begin
        tx_dllp       = 32'd0;
        tx_dllp_valid = 1'b0;

        if (dl_enable)
        begin
            case (state)

                //======================================
                // FC_INIT1 DLLPs
                //======================================

                FC_INIT1_P:
                begin
                    tx_dllp       = set_fc_dllp(InitFC1_P, PH, PD);
                    tx_dllp_valid = 1'b1;
                end

                FC_INIT1_NP:
                begin
                    tx_dllp       = set_fc_dllp(InitFC1_NP, NPH, NPD);
                    tx_dllp_valid = 1'b1;
                end

                FC_INIT1_CPL:
                begin
                    tx_dllp       = set_fc_dllp(InitFC1_Cpl, CPLH, CPLD);
                    tx_dllp_valid = 1'b1;
                end


                //======================================
                // FC_INIT2 DLLPs
                //======================================

                FC_INIT2_P:
                begin
                    tx_dllp       = set_fc_dllp(InitFC2_P, PH, PD);
                    tx_dllp_valid = 1'b1;
                end

                FC_INIT2_NP:
                begin
                    tx_dllp       = set_fc_dllp(InitFC2_NP, NPH, NPD);
                    tx_dllp_valid = 1'b1;
                end

                FC_INIT2_CPL:
                begin
                    tx_dllp       = set_fc_dllp(InitFC2_Cpl, CPLH, CPLD);
                    tx_dllp_valid = 1'b1;
                end

                default: ;

            endcase
        end
    end

endmodule
