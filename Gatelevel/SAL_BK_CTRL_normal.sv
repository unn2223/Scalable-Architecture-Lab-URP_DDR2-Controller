`timescale 1ns/1ps
`include "TIME_SCALE.svh"
`include "SAL_DDR_PARAMS.svh"

module SAL_BK_CTRL
#(
    parameter                   BK_ID   = 0
)
(
    input                       clk,
    input                       rst_n,

    TIMING_IF.MON               timing_if,
    REQ_IF.DST                  req_if,

    output bk_req_t             bk_reqs,
    input  bk_gnt_t             bk_gnts,
    
    input  wire                 ref_req_i,
    output logic                ref_gnt_o
);

    //==========================================================================
    // 1. State Encoding (Binary: 3-bit)
    //==========================================================================
    wire [2:0] state_q;  // Current State
    wire [2:0] state_n;  // Next State
    wire [2:0] state_qn; // Inverted outputs for decoding

    // 3-bit DFF
    DFF_N #(3) u_dff_state (.CLK(clk), .RST_n(rst_n), .D(state_n), .Q(state_q), .QN());

    // Inverters for decoding
    INV u_inv_q0 (.A(state_q[0]), .Y(state_qn[0]));
    INV u_inv_q1 (.A(state_q[1]), .Y(state_qn[1]));
    INV u_inv_q2 (.A(state_q[2]), .Y(state_qn[2]));


    //==========================================================================
    // 2. State Decoder (Logic to generate One-Hot signals)
    //==========================================================================
    wire st_idle, st_activating, st_bank_active, st_reading;
    wire st_writing, st_precharging, st_refreshing;

    // IDLE (000): NOR3(q2, q1, q0)
    NOR3 u_dec_idle (.A1(state_q[2]), .A2(state_q[1]), .A3(state_q[0]), .Y(st_idle));

    // ACTIVATING (001): ~q2 & ~q1 & q0
    wire dec_act_mid;
    NOR2 u_dec_act_pre (.A1(state_q[2]), .A2(state_q[1]), .Y(dec_act_mid));
    AND2 u_dec_act     (.A1(dec_act_mid), .A2(state_q[0]), .Y(st_activating));

    // BANK_ACTIVE (010): ~q2 & q1 & ~q0
    wire dec_ba_mid;
    NOR2 u_dec_ba_pre (.A1(state_q[2]), .A2(state_q[0]), .Y(dec_ba_mid));
    AND2 u_dec_ba     (.A1(dec_ba_mid), .A2(state_q[1]), .Y(st_bank_active));

    // READING (011): ~q2 & q1 & q0
    AND3 u_dec_rd (.A1(state_qn[2]), .A2(state_q[1]), .A3(state_q[0]), .Y(st_reading));

    // WRITING (100): q2 & ~q1 & ~q0
    wire dec_wr_mid;
    NOR2 u_dec_wr_pre (.A1(state_q[1]), .A2(state_q[0]), .Y(dec_wr_mid));
    AND2 u_dec_wr     (.A1(state_q[2]), .A2(dec_wr_mid), .Y(st_writing));

    // PRECHARGING (101): q2 & ~q1 & q0
    AND3 u_dec_pre (.A1(state_q[2]), .A2(state_qn[1]), .A3(state_q[0]), .Y(st_precharging));

    // REFRESHING (110): q2 & q1 & ~q0
    AND3 u_dec_ref (.A1(state_q[2]), .A2(state_q[1]), .A3(state_qn[0]), .Y(st_refreshing));


    //==========================================================================
    // 3. Timers & Handshake Signals
    //==========================================================================
    // Internal control signals
    wire act_go, wr_go, rd_go, pre_go, ref_go;
    
    // Handshake
    AND2 u_act_go (.A1(bk_reqs.act_req), .A2(bk_gnts.act_gnt), .Y(act_go));
    AND2 u_wr_go  (.A1(bk_reqs.wr_req),  .A2(bk_gnts.wr_gnt),  .Y(wr_go));
    AND2 u_rd_go  (.A1(bk_reqs.rd_req),  .A2(bk_gnts.rd_gnt),  .Y(rd_go));
    AND2 u_pre_go (.A1(bk_reqs.pre_req), .A2(bk_gnts.pre_gnt), .Y(pre_go));
    AND2 u_ref_go (.A1(bk_reqs.ref_req), .A2(bk_gnts.ref_gnt), .Y(ref_go));

    // Timers (Standard Logic)
    logic [`T_RFC_WIDTH-1:0] main_cntr, main_cntr_n, main_cntr_m1, cntr_val;
    logic [`T_WTR_WIDTH-1:0] twtr_cntr, twtr_cntr_n, twtr_cntr_m1;
    logic [`T_RAS_WIDTH-1:0] tras_cntr, tras_cntr_n, tras_cntr_m1;
    logic [`T_RTP_WIDTH-1:0] trtp_cntr, trtp_cntr_n, trtp_cntr_m1;
    logic [`ROW_OPEN_WIDTH-1:0] row_open_cntr, row_open_cntr_n, row_open_cntr_m1;
    logic [`T_WTP_WIDTH-1:0] twtp_cntr, twtp_cntr_n, twtp_cntr_m1;
    logic [`T_RC_WIDTH-1:0] trc_cntr, trc_cntr_n, trc_cntr_m1;

    logic cntr_load_en, row_open_rst;
    logic twtr_met, row_open_expired, tras_met, trtp_met, twtp_met, trc_met;
    wire cntr_z; 

    // Timer Instantiations
    DFF_N #(`T_RFC_WIDTH) u_dff_main_cntr (.CLK(clk), .RST_n(rst_n), .D(main_cntr_n), .Q(main_cntr), .QN());
    DEC8_FAST u_dec8_main_cntr_m1 (.A({{(8-`T_RFC_WIDTH){1'b0}}, main_cntr}), .Y(main_cntr_m1));
    MUX21_N #(`T_RFC_WIDTH) u_mux_main_cntr_n (.A1(cntr_val), .A2(main_cntr_m1), .S0(cntr_load_en), .Y(main_cntr_n));
    EQZERO8 u_eqzero_main_cntr (.A({{(8-`T_RFC_WIDTH){1'b0}}, main_cntr}), .Y(cntr_z));

    DFF_N #(`T_WTR_WIDTH) u_dff_twtr_cntr (.CLK(clk), .RST_n(rst_n), .D(twtr_cntr_n), .Q(twtr_cntr), .QN());
    DEC8_FAST u_dec8_twtr_cntr_m1 (.A({{(8-`T_WTR_WIDTH){1'b0}}, twtr_cntr}), .Y(twtr_cntr_m1));
    MUX21_N #(`T_WTR_WIDTH) u_mux_twtr_cntr_n (.A1(timing_if.t_wtr_m1), .A2(twtr_cntr_m1), .S0(bk_gnts.wr_gnt), .Y(twtr_cntr_n));
    EQZERO8 u_eqzero_twtr_met (.A({{(8-`T_WTR_WIDTH){1'b0}}, twtr_cntr}), .Y(twtr_met));

    DFF_N #(`T_RAS_WIDTH) u_dff_tras_cntr (.CLK(clk), .RST_n(rst_n), .D(tras_cntr_n), .Q(tras_cntr), .QN());
    DEC8_FAST u_dec8_tras_cntr_m1 (.A({{(8-`T_RAS_WIDTH){1'b0}}, tras_cntr}), .Y(tras_cntr_m1));
    MUX21_N #(`T_RAS_WIDTH) u_mux_tras_cntr_n (.A1(timing_if.t_ras_m1), .A2(tras_cntr_m1), .S0(bk_gnts.act_gnt), .Y(tras_cntr_n));
    EQZERO8 u_eqzero_tras_met (.A({{(8-`T_RAS_WIDTH){1'b0}}, tras_cntr}), .Y(tras_met));

    DFF_N #(`T_RTP_WIDTH) u_dff_trtp_cntr (.CLK(clk), .RST_n(rst_n), .D(trtp_cntr_n), .Q(trtp_cntr), .QN());
    DEC8_FAST u_dec8_trtp_cntr_m1 (.A({{(8-`T_RTP_WIDTH){1'b0}}, trtp_cntr}), .Y(trtp_cntr_m1));
    MUX21_N #(`T_RTP_WIDTH) u_mux_trtp_cntr_n (.A1(timing_if.t_rtp_m1), .A2(trtp_cntr_m1), .S0(bk_gnts.rd_gnt), .Y(trtp_cntr_n));
    EQZERO8 u_eqzero_trtp_met (.A({{(8-`T_RTP_WIDTH){1'b0}}, trtp_cntr}), .Y(trtp_met));

    DFF_N #(`ROW_OPEN_WIDTH) u_dff_row_open_cntr (.CLK(clk), .RST_n(rst_n), .D(row_open_cntr_n), .Q(row_open_cntr), .QN());
    DEC8_FAST u_dec8_row_open_cntr_m1 (.A({{(8-`ROW_OPEN_WIDTH){1'b0}}, row_open_cntr}), .Y(row_open_cntr_m1));
    OR3 u_or_row_open_rst (.A1(bk_gnts.act_gnt), .A2(bk_gnts.rd_gnt), .A3(bk_gnts.wr_gnt), .Y(row_open_rst));
    MUX21_N #(`ROW_OPEN_WIDTH) u_mux_row_open_cntr_n (.A1(timing_if.row_open_cnt), .A2(row_open_cntr_m1), .S0(row_open_rst), .Y(row_open_cntr_n));
    EQZERO8 u_eqzero_row_open_expired (.A({{(8-`ROW_OPEN_WIDTH){1'b0}}, row_open_cntr}), .Y(row_open_expired));

    DFF_N #(`T_WTP_WIDTH) u_dff_twtp_cntr (.CLK(clk), .RST_n(rst_n), .D(twtp_cntr_n), .Q(twtp_cntr), .QN());
    DEC8_FAST u_dec8_twtp_cntr_m1 (.A({{(8-`T_WTP_WIDTH){1'b0}}, twtp_cntr}), .Y(twtp_cntr_m1));
    MUX21_N #(`T_WTP_WIDTH) u_mux_twtp_cntr_n (.A1(timing_if.t_wtp_m1), .A2(twtp_cntr_m1), .S0(bk_gnts.wr_gnt), .Y(twtp_cntr_n));
    EQZERO8 u_eqzero_twtp_met (.A({{(8-`T_WTP_WIDTH){1'b0}}, twtp_cntr}), .Y(twtp_met));

    DFF_N #(`T_RC_WIDTH) u_dff_trc_cntr (.CLK(clk), .RST_n(rst_n), .D(trc_cntr_n), .Q(trc_cntr), .QN());
    DEC8_FAST u_dec8_trc_cntr_m1 (.A({{(8-`T_RC_WIDTH){1'b0}}, trc_cntr}), .Y(trc_cntr_m1));
    MUX21_N #(`T_RC_WIDTH) u_mux_trc_cntr_n (.A1(timing_if.t_rc_m1), .A2(trc_cntr_m1), .S0(bk_gnts.act_gnt), .Y(trc_cntr_n));
    EQZERO8 u_eqzero_trc_met (.A({{(8-`T_RC_WIDTH){1'b0}}, trc_cntr}), .Y(trc_met));


    //==========================================================================
    // 4. Counter Load Logic
    //==========================================================================
    wire [7:0] t_rfc_m2, t_rcd_m2, t_ccd_m2, t_rp_m2;
    DEC8_FAST u_dec_rfc (.A({{(8-`T_RFC_WIDTH){1'b0}}, timing_if.t_rfc_m1}), .Y(t_rfc_m2));
    DEC8_FAST u_dec_rcd (.A({{(8-`T_RCD_WIDTH){1'b0}}, timing_if.t_rcd_m1}), .Y(t_rcd_m2));
    DEC8_FAST u_dec_ccd (.A({{(8-`T_CCD_WIDTH){1'b0}}, timing_if.t_ccd_m1}), .Y(t_ccd_m2));
    DEC8_FAST u_dec_rp  (.A({{(8-`T_RP_WIDTH ){1'b0}}, timing_if.t_rp_m1 }), .Y(t_rp_m2 ));

    wire [7:0] ref_cntr_val, act_cntr_val, rd_cntr_val, wr_cntr_val, pre_cntr_val;
    wire [7:0] cntr_val1, cntr_val2;
    genvar i;
    generate
        for (i = 0; i < `T_RFC_WIDTH; i = i + 1) begin : GEN_CNTR_LOAD_EN
            AND2 u_and_ref_val (.A1(ref_go), .A2(t_rfc_m2[i]), .Y(ref_cntr_val[i]));
            AND2 u_and_act_val (.A1(act_go), .A2(t_rcd_m2[i]), .Y(act_cntr_val[i]));
            AND2 u_and_rd_val  (.A1(rd_go),  .A2(t_ccd_m2[i]), .Y(rd_cntr_val[i]) );
            AND2 u_and_wr_val  (.A1(wr_go),  .A2(t_ccd_m2[i]), .Y(wr_cntr_val[i]) );
            AND2 u_and_pre_val (.A1(pre_go), .A2(t_rp_m2[i]),  .Y(pre_cntr_val[i]));
            NOR2 u_nor_val1 (.A1(ref_cntr_val[i]), .A2(act_cntr_val[i]), .Y(cntr_val1[i]));
            NOR3 u_nor_val2 (.A1(rd_cntr_val[i]), .A2(wr_cntr_val[i]), .A3(pre_cntr_val[i]), .Y(cntr_val2[i]));
            NAND2 u_and_val (.A1(cntr_val1[i]), .A2(cntr_val2[i]), .Y(cntr_val[i]));
        end
    endgenerate

    wire ctrl_load_en1, ctrl_load_en2;
    NOR2 u_nor_ctrl_load1 (.A1(ref_go), .A2(act_go), .Y(ctrl_load_en1));
    NOR3 u_nor_ctrl_load2 (.A1(rd_go), .A2(wr_go), .A3(pre_go), .Y(ctrl_load_en2));
    NAND2 u_and_ctrl_load (.A1(ctrl_load_en1), .A2(ctrl_load_en2), .Y(cntr_load_en));


    //==========================================================================
    // 5. Current Row Address Logic
    //==========================================================================
    dram_ra_t cur_ra, cur_ra_n;
    wire cur_ra_eq;

    EQ15_FAST u_rowhit (.A({{{15-$bits(cur_ra)}{1'b0}}, cur_ra}), 
                        .B({{{15-$bits(req_if.ra)}{1'b0}}, req_if.ra}), .Y(cur_ra_eq));

    DFF_N #(`DRAM_RA_WIDTH) u_dff_cur_ra (.CLK(clk), .RST_n(rst_n), .D(cur_ra_n), .Q(cur_ra), .QN());
    MUX21_N #(`DRAM_RA_WIDTH) u_mux_cur_ra_n (.A1(req_if.ra), .A2(cur_ra), .S0(act_go), .Y(cur_ra_n));


    //==========================================================================
    // 6. Request Generation (Gate-Level)
    //==========================================================================
    // Refresh
    AND2 u_ref_req (.A1(st_idle), .A2(ref_req_i), .Y(bk_reqs.ref_req));

    // Active
    wire w_act_req1, w_act_req2, n_ref_req_i;
    INV u_inv_ref_req (.A(ref_req_i), .Y(n_ref_req_i));
    NAND2 u_act_req1 (.A1(st_idle), .A2(n_ref_req_i), .Y(w_act_req1));
    NAND2 u_act_req2 (.A1(req_if.valid), .A2(trc_met), .Y(w_act_req2));
    NOR2  u_act_req  (.A1(w_act_req1), .A2(w_act_req2), .Y(bk_reqs.act_req));

    // Write
    wire wr_req1, wr_req2;
    NAND2 u_wr_req1 (.A1(st_bank_active), .A2(req_if.valid), .Y(wr_req1));
    NAND2 u_wr_req2 (.A1(cur_ra_eq), .A2(req_if.wr), .Y(wr_req2));
    NOR2 u_wr_req   (.A1(wr_req1), .A2(wr_req2), .Y(bk_reqs.wr_req));

    // Read
    wire rd_req1, rd_req2, req_rd;
    NAND3 u_rd_req1 (.A1(st_bank_active), .A2(req_if.valid), .A3(cur_ra_eq), .Y(rd_req1));
    INV   u_inv_req_rd (.A(req_if.wr), .Y(req_rd));
    NAND2 u_rd_req2 (.A1(req_rd), .A2(twtr_met), .Y(rd_req2));
    NOR2  u_rd_req  (.A1(rd_req1), .A2(rd_req2), .Y(bk_reqs.rd_req));

    // Precharge
    wire n_cur_ra_eq, n_row_open_expired;
    wire pre_req1, pre_req2, pre_req3, pre_req4;
    INV u_inv_row_hit (.A(cur_ra_eq), .Y(n_cur_ra_eq));
    INV u_inv_row_exp (.A(row_open_expired), .Y(n_row_open_expired));
    NAND2 u_pre_req1 (.A1(req_if.valid), .A2(n_cur_ra_eq), .Y(pre_req1));
    NAND2 u_pre_req2 (.A1(pre_req1), .A2(n_row_open_expired), .Y(pre_req2));
    NAND2 u_pre_req3 (.A1(st_bank_active), .A2(pre_req2), .Y(pre_req3));
    NAND3 u_pre_req4 (.A1(tras_met), .A2(trtp_met), .A3(twtp_met), .Y(pre_req4));
    NOR2  u_pre_req  (.A1(pre_req3), .A2(pre_req4), .Y(bk_reqs.pre_req));

    // Payload MUXes
    BUF_N #($bits(dram_ba_t)) u_bk_req_ba (.A(BK_ID), .Y(bk_reqs.ba));
    MUX21_N #($bits(dram_ra_t)) u_bk_req_ra (.A1(req_if.ra), .A2(cur_ra), .S0(req_if.valid), .Y(bk_reqs.ra));
    MUX21_N #($bits(dram_ca_t)) u_bk_req_ca (.A1(req_if.ca), .A2({$bits(dram_ca_t){1'b0}}), .S0(req_if.valid), .Y(bk_reqs.ca));
    MUX21_N #($bits(seq_num_t)) u_bk_req_seq (.A1(req_if.seq_num), .A2({$bits(seq_num_t){1'b0}}), .S0(req_if.valid), .Y(bk_reqs.seq_num));
    MUX21_N #($bits(axi_id_t)) u_bk_req_id (.A1(req_if.id), .A2({$bits(axi_id_t){1'b0}}), .S0(req_if.valid), .Y(bk_reqs.id));
    MUX21_N #($bits(axi_len_t)) u_bk_req_len (.A1(req_if.len), .A2({$bits(axi_len_t){1'b0}}), .S0(req_if.valid), .Y(bk_reqs.len));

    // Outputs
    AND2 u_ref_gnt_o (.A1(bk_reqs.ref_req), .A2(bk_gnts.ref_gnt), .Y(ref_gnt_o));
    OR2 u_req_ready (.A1(rd_go), .A2(wr_go), .Y(req_if.ready));


    //==========================================================================
    // 7. Next State Logic (NAND/NOR Area Optimized)
    //==========================================================================
    wire n_cntr_z;
    INV u_inv_cntr_z (.A(cntr_z), .Y(n_cntr_z));

    // --- Generate Target States (Active High via NAND-NAND) ---

    // 1. Target: ACTIVATING
    wire n_tr_to_act, n_stay_act, target_act;
    NAND2 u_nand_tr_act (.A1(st_idle), .A2(act_go), .Y(n_tr_to_act));
    NAND2 u_nand_stay_act (.A1(st_activating), .A2(n_cntr_z), .Y(n_stay_act));
    NAND2 u_nand_tgt_act (.A1(n_tr_to_act), .A2(n_stay_act), .Y(target_act));

    // 2. Target: BANK_ACTIVE
    wire n_tr_act_ba, n_tr_wr_ba, n_tr_rd_ba, n_stay_ba;
    wire ba_exit, n_ba_exit, target_ba;

    NAND2 u_nand_tr_act_ba (.A1(st_activating), .A2(cntr_z), .Y(n_tr_act_ba));
    NAND2 u_nand_tr_wr_ba  (.A1(st_writing),    .A2(cntr_z), .Y(n_tr_wr_ba));
    NAND2 u_nand_tr_rd_ba  (.A1(st_reading),    .A2(cntr_z), .Y(n_tr_rd_ba));
    
    OR3 u_or_ba_exit (.A1(wr_go), .A2(rd_go), .A3(pre_go), .Y(ba_exit));
    INV u_inv_ba_exit (.A(ba_exit), .Y(n_ba_exit));
    NAND2 u_nand_stay_ba (.A1(st_bank_active), .A2(n_ba_exit), .Y(n_stay_ba));

    NAND2 u_nand_ba_grp1 (.A1(n_tr_act_ba), .A2(n_tr_wr_ba), .Y(n_ba_grp1));
    NAND2 u_nand_ba_grp2 (.A1(n_tr_rd_ba),  .A2(n_stay_ba),  .Y(n_ba_grp2));
    OR2   u_or_tgt_ba    (.A1(n_ba_grp1),   .A2(n_ba_grp2),  .Y(target_ba));

    // 3. Target: READING
    wire n_tr_to_rd, n_stay_rd, target_rd;
    NAND2 u_nand_tr_rd (.A1(st_bank_active), .A2(rd_go), .Y(n_tr_to_rd));
    NAND2 u_nand_stay_rd (.A1(st_reading), .A2(n_cntr_z), .Y(n_stay_rd));
    NAND2 u_nand_tgt_rd (.A1(n_tr_to_rd), .A2(n_stay_rd), .Y(target_rd));

    // 4. Target: WRITING
    wire n_tr_to_wr, n_stay_wr, target_wr;
    NAND2 u_nand_tr_wr (.A1(st_bank_active), .A2(wr_go), .Y(n_tr_to_wr));
    NAND2 u_nand_stay_wr (.A1(st_writing), .A2(n_cntr_z), .Y(n_stay_wr));
    NAND2 u_nand_tgt_wr (.A1(n_tr_to_wr), .A2(n_stay_wr), .Y(target_wr));

    // 5. Target: PRECHARGING
    wire n_tr_to_pre, n_stay_pre, target_pre;
    NAND2 u_nand_tr_pre (.A1(st_bank_active), .A2(pre_go), .Y(n_tr_to_pre));
    NAND2 u_nand_stay_pre (.A1(st_precharging), .A2(n_cntr_z), .Y(n_stay_pre));
    NAND2 u_nand_tgt_pre (.A1(n_tr_to_pre), .A2(n_stay_pre), .Y(target_pre));

    // 6. Target: REFRESHING
    wire n_tr_to_ref, n_stay_ref, target_ref;
    NAND2 u_nand_tr_ref (.A1(st_idle), .A2(ref_go), .Y(n_tr_to_ref));
    NAND2 u_nand_stay_ref (.A1(st_refreshing), .A2(n_cntr_z), .Y(n_stay_ref));
    NAND2 u_nand_tgt_ref (.A1(n_tr_to_ref), .A2(n_stay_ref), .Y(target_ref));

    // --- Bit Generation (OR using NAND + INV) ---
    // Prepare Inverted Targets for Final NAND aggregation
    wire n_tgt_act, n_tgt_ba, n_tgt_rd, n_tgt_wr, n_tgt_pre, n_tgt_ref;
    
    INV u_inv_t_act (.A(target_act), .Y(n_tgt_act));
    INV u_inv_t_ba  (.A(target_ba),  .Y(n_tgt_ba));
    INV u_inv_t_rd  (.A(target_rd),  .Y(n_tgt_rd));
    INV u_inv_t_wr  (.A(target_wr),  .Y(n_tgt_wr));
    INV u_inv_t_pre (.A(target_pre), .Y(n_tgt_pre));
    INV u_inv_t_ref (.A(target_ref), .Y(n_tgt_ref));

    // state_n[0] = Act | Rd | Pre
    NAND3 u_gen_bit0 (.A1(n_tgt_act), .A2(n_tgt_rd), .A3(n_tgt_pre), .Y(state_n[0]));

    // state_n[1] = BA | Rd | Ref
    NAND3 u_gen_bit1 (.A1(n_tgt_ba),  .A2(n_tgt_rd), .A3(n_tgt_ref), .Y(state_n[1]));

    // state_n[2] = Wr | Pre | Ref
    NAND3 u_gen_bit2 (.A1(n_tgt_wr),  .A2(n_tgt_pre),.A3(n_tgt_ref), .Y(state_n[2]));

endmodule