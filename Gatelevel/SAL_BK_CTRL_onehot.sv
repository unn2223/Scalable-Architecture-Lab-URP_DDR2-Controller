`timescale 1ns/1ps
`include "TIME_SCALE.svh"
`include "SAL_DDR_PARAMS.svh"

module SAL_BK_CTRL
#(
    parameter                   BK_ID   = 0
)
(
    // clock & reset
    input                       clk,
    input                       rst_n,

    // timing parameters
    TIMING_IF.MON               timing_if,

    // request from the address decoder
    REQ_IF.DST                  req_if,

    // request to the scheduler
    output  bk_req_t            bk_reqs,
    input   bk_gnt_t            bk_gnts,
    
    // per-bank auto-refresh requests
    input   wire                ref_req_i,
    output  logic               ref_gnt_o
);
    typedef enum int unsigned {
        S_IDLE,
        S_ACTIVATING,
        S_BANK_ACTIVE,
        S_READING,
        S_WRITING,
        S_PRECHARGING,
        S_REFRESHING
    } state_idx_t;

    logic [6:0] state, state_n;
    dram_ra_t   cur_ra, cur_ra_n;

    logic [`T_RFC_WIDTH-1:0] main_cntr, main_cntr_n, main_cntr_m1, cntr_val;
    logic [`T_WTR_WIDTH-1:0] twtr_cntr, twtr_cntr_n, twtr_cntr_m1;
    logic [`T_RAS_WIDTH-1:0] tras_cntr, tras_cntr_n, tras_cntr_m1;
    logic [`T_RTP_WIDTH-1:0] trtp_cntr, trtp_cntr_n, trtp_cntr_m1;
    logic [`ROW_OPEN_WIDTH-1:0] row_open_cntr, row_open_cntr_n, row_open_cntr_m1;
    logic [`T_WTP_WIDTH-1:0] twtp_cntr, twtp_cntr_n, twtp_cntr_m1;
    logic [`T_RC_WIDTH-1:0] trc_cntr, trc_cntr_n, trc_cntr_m1;

    logic cntr_load_en;
    logic row_open_rst;

    logic twtr_met, row_open_expired, tras_met, trtp_met, twtp_met, trc_met;

    wire act_go, cntr_z, wr_go, rd_go, pre_go, ref_go;
    wire n_cntr_z, n_ref_req_i, n_act_go, n_wr_go, n_ref_go;

    // Timer Counters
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
            AND2 u_and_ref_cntr_val (.A1(ref_go), .A2(t_rfc_m2[i]), .Y(ref_cntr_val[i]));
            AND2 u_and_act_cntr_val (.A1(act_go), .A2(t_rcd_m2[i]), .Y(act_cntr_val[i]));
            AND2 u_and_rd_cntr_val  (.A1(rd_go),  .A2(t_ccd_m2[i]), .Y(rd_cntr_val[i]) );
            AND2 u_and_wr_cntr_val  (.A1(wr_go),  .A2(t_ccd_m2[i]), .Y(wr_cntr_val[i]) );
            AND2 u_and_pre_cntr_val (.A1(pre_go), .A2(t_rp_m2[i]), .Y(pre_cntr_val[i]));
            NOR2 u_nor_cntr_val1 (.A1(ref_cntr_val[i]), .A2(act_cntr_val[i]), .Y(cntr_val1[i]));
            NOR3 u_nor_cntr_val2 (.A1(rd_cntr_val[i]), .A2(wr_cntr_val[i]), .A3(pre_cntr_val[i]), .Y(cntr_val2[i]));
            NAND2 u_and_cntr_val (.A1(cntr_val1[i]), .A2(cntr_val2[i]), .Y(cntr_val[i]));
        end
    endgenerate

    wire ctrl_load_en1, ctrl_load_en2;
    NOR2 u_nor_ctrl_load_en1 (.A1(ref_go), .A2(act_go), .Y(ctrl_load_en1));
    NOR3 u_nor_ctrl_load_en2 (.A1(rd_go), .A2(wr_go), .A3(pre_go), .Y(ctrl_load_en2));
    NAND2 u_and_ctrl_load_en (.A1(ctrl_load_en1), .A2(ctrl_load_en2), .Y(cntr_load_en));

    wire cur_ra_eq;
    EQ15_FAST u_rowhit (.A({{{15-$bits(cur_ra)}{1'b0}}, cur_ra}),
                        .B({{{15-$bits(req_if.ra)}{1'b0}}, req_if.ra}), .Y(cur_ra_eq));

    // state, cur_ra
    DFF_N #(7) u_dff_state (.CLK(clk), .RST_n(rst_n), .D(state_n), .Q(state), .QN());
    DFF_N #(`DRAM_RA_WIDTH) u_dff_cur_ra (.CLK(clk), .RST_n(rst_n), .D(cur_ra_n), .Q(cur_ra), .QN());

    // bk_reqs
    AND2 u_ref_req (.A1(state[S_IDLE]), .A2(ref_req_i), .Y(bk_reqs.ref_req));

    wire w_act_req1, w_act_req2;
    INV u_inv_ref_req_i (.A(ref_req_i), .Y(n_ref_req_i));
    NAND2 u_act_req1 (.A1(state[S_IDLE]), .A2(n_ref_req_i), .Y(w_act_req1));
    NAND2 u_act_req2 (.A1(req_if.valid), .A2(trc_met), .Y(w_act_req2));
    NOR2  u_act_req   (.A1(w_act_req1), .A2(w_act_req2), .Y(bk_reqs.act_req));

    wire wr_req1, wr_req2;
    NAND2 u_wr_req1 (.A1(state[S_BANK_ACTIVE]), .A2(req_if.valid), .Y(wr_req1));
    NAND2 u_wr_req2 (.A1(cur_ra_eq), .A2(req_if.wr), .Y(wr_req2));
    NOR2 u_wr_req   (.A1(wr_req1), .A2(wr_req2), .Y(bk_reqs.wr_req));

    wire rd_req1, rd_req2, req_rd;
    NAND3 u_rd_req1 (.A1(state[S_BANK_ACTIVE]), .A2(req_if.valid), .A3(cur_ra_eq), .Y(rd_req1));
    INV  u_inv_req_rd (.A(req_if.wr), .Y(req_rd));
    NAND2 u_rd_req2 (.A1(req_rd), .A2(twtr_met), .Y(rd_req2));
    NOR2 u_rd_req   (.A1(rd_req1), .A2(rd_req2), .Y(bk_reqs.rd_req));

    BUF_N #($bits(dram_ba_t)) u_bk_req_ba (.A(BK_ID), .Y(bk_reqs.ba));
    MUX21_N #($bits(dram_ra_t)) u_bk_req_ra (.A1(req_if.ra), .A2(cur_ra), .S0(req_if.valid), .Y(bk_reqs.ra));
    MUX21_N #($bits(dram_ca_t)) u_bk_req_ca (.A1(req_if.ca), .A2({$bits(dram_ca_t){1'b0}}), .S0(req_if.valid), .Y(bk_reqs.ca));
    MUX21_N #($bits(seq_num_t)) u_bk_req_seq (.A1(req_if.seq_num), .A2({$bits(seq_num_t){1'b0}}), .S0(req_if.valid), .Y(bk_reqs.seq_num));
    MUX21_N #($bits(axi_id_t)) u_bk_req_id (.A1(req_if.id), .A2({$bits(axi_id_t){1'b0}}), .S0(req_if.valid), .Y(bk_reqs.id));
    MUX21_N #($bits(axi_len_t)) u_bk_req_len (.A1(req_if.len), .A2({$bits(axi_len_t){1'b0}}), .S0(req_if.valid), .Y(bk_reqs.len));

    wire n_cur_ra_eq, n_row_open_expired;
    wire pre_req1, pre_req2, pre_req3, pre_req4;
    INV u_inv_row_hit (.A(cur_ra_eq), .Y(n_cur_ra_eq));
    INV u_inv_row_open_expired (.A(row_open_expired), .Y(n_row_open_expired));
    NAND2 u_pre_req1 (.A1(req_if.valid), .A2(n_cur_ra_eq), .Y(pre_req1));
    NAND2 u_pre_req2 (.A1(pre_req1), .A2(n_row_open_expired), .Y(pre_req2));
    NAND2 u_pre_req3 (.A1(state[S_BANK_ACTIVE]), .A2(pre_req2), .Y(pre_req3));
    NAND3 u_pre_req4 (.A1(tras_met), .A2(trtp_met), .A3(twtp_met), .Y(pre_req4));
    NOR2 u_pre_req   (.A1(pre_req3), .A2(pre_req4), .Y(bk_reqs.pre_req));

    AND2 u_act_go (.A1(bk_reqs.act_req), .A2(bk_gnts.act_gnt), .Y(act_go));
    AND2 u_wr_go  (.A1(bk_reqs.wr_req), .A2(bk_gnts.wr_gnt),  .Y(wr_go));
    AND2 u_rd_go  (.A1(bk_reqs.rd_req), .A2(bk_gnts.rd_gnt),  .Y(rd_go));
    AND2 u_pre_go (.A1(bk_reqs.pre_req), .A2(bk_gnts.pre_gnt), .Y(pre_go));
    AND2 u_ref_go (.A1(bk_reqs.ref_req), .A2(bk_gnts.ref_gnt), .Y(ref_go));
    AND2 u_ref_gnt (.A1(bk_reqs.ref_req), .A2(bk_gnts.ref_gnt), .Y(ref_gnt_o));

    OR2 u_req_ready (.A1(rd_go), .A2(wr_go), .Y(req_if.ready));
    MUX21_N #(`DRAM_RA_WIDTH) u_mux_cur_ra_n (.A1(req_if.ra), .A2(cur_ra), .S0(act_go), .Y(cur_ra_n));

    // Next State Logic
    wire w13, w2, w157, w162, w165, w168, w310, w306, w284, w278, w298, w294,
         w203, n201, w8, w3, w296, w288, w300, w286, w304, w290, w308, w276;

    INV  u_inv_cntr_z  (.A(cntr_z), .Y(n_cntr_z));
    INV  u_inv_act_go  (.A(act_go), .Y(n_act_go));
    INV  u_inv_wr_go   (.A(wr_go),  .Y(n_wr_go));
    INV  u_inv_ref_go  (.A(ref_go), .Y(n_ref_go));

    AND2 u_and13       (.A1(cntr_z), .A2(state[S_PRECHARGING]), .Y(w13));
    AND3 u_and2        (.A1(n_act_go), .A2(state[S_IDLE]),        .A3(n_ref_go), .Y(w2));
    NOR2 u_nor157      (.A1(w13), .A2(w2),                   .Y(w157));

    NOR3 u_nor162      (.A1(state[S_REFRESHING]), .A2(state[S_PRECHARGING]), .A3(state[S_WRITING]), .Y(w162));
    NOR2 u_nor165      (.A1(state[S_READING]), .A2(state[S_BANK_ACTIVE]), .Y(w165));
    NOR2 u_nor168      (.A1(state[S_ACTIVATING]), .A2(state[S_IDLE]),        .Y(w168));
    NAND3 u_nand310    (.A1(w162), .A2(w165),                 .A3(w168), .Y(w310));
    NAND2 u_nand306    (.A1(state[S_REFRESHING]), .A2(cntr_z),               .Y(w306));
    NAND3 u_nand_idle  (.A1(w157), .A2(w310),                 .A3(w306), .Y(state_n[S_IDLE]));

    NAND2 u_nand284    (.A1(state[S_ACTIVATING]), .A2(n_cntr_z),             .Y(w284));
    NAND3 u_nand278    (.A1(act_go), .A2(state[S_IDLE]),        .A3(n_ref_go), .Y(w278));
    NAND2 u_nand_act   (.A1(w284), .A2(w278),                 .Y(state_n[S_ACTIVATING]));

    NAND2 u_nand298    (.A1(state[S_WRITING]), .A2(cntr_z),               .Y(w298));
    NAND2 u_nand294    (.A1(state[S_READING]), .A2(cntr_z),               .Y(w294));
    NAND2 u_nand203    (.A1(w298), .A2(w294),                 .Y(w203));
    NOR2  u_nor201     (.A1(pre_go), .A2(rd_go),                .Y(n201));
    AND3  u_and8       (.A1(n201), .A2(state[S_BANK_ACTIVE]), .A3(n_wr_go), .Y(w8));
    AND2  u_and3       (.A1(state[S_ACTIVATING]), .A2(cntr_z),               .Y(w3));
    OR3   u_or_bank    (.A1(w203), .A2(w8),                   .A3(w3), .Y(state_n[S_BANK_ACTIVE]));

    NAND2 u_nand296    (.A1(state[S_READING]), .A2(n_cntr_z),             .Y(w296));
    NAND2 u_nand288    (.A1(rd_go), .A2(state[S_BANK_ACTIVE]), .Y(w288));
    NAND2 u_nand_read  (.A1(w296), .A2(w288),                 .Y(state_n[S_READING]));

    NAND2 u_nand300    (.A1(state[S_WRITING]), .A2(n_cntr_z),             .Y(w300));
    NAND2 u_nand286    (.A1(wr_go), .A2(state[S_BANK_ACTIVE]), .Y(w286));
    NAND2 u_nand_write (.A1(w300), .A2(w286),                 .Y(state_n[S_WRITING]));

    NAND2 u_nand304    (.A1(state[S_PRECHARGING]), .A2(n_cntr_z),            .Y(w304));
    NAND2 u_nand290    (.A1(pre_go), .A2(state[S_BANK_ACTIVE]), .Y(w290));
    NAND2 u_nand_pre   (.A1(w304), .A2(w290),                 .Y(state_n[S_PRECHARGING]));

    NAND2 u_nand308    (.A1(state[S_REFRESHING]), .A2(n_cntr_z),             .Y(w308));
    NAND2 u_nand276    (.A1(ref_go), .A2(state[S_IDLE]),        .Y(w276));
    NAND2 u_nand_ref   (.A1(w308), .A2(w276),                 .Y(state_n[S_REFRESHING]));

endmodule
