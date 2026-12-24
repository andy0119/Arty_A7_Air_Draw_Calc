`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tb_demo : 把 tb_ui 存下的一連串畫面狀態轉成 HDMI 影格 (tools/gen_demo.py 用)
//   range.hex: 第一張、最後一張的編號
//   每一張需要 cam_<n>.hex (相機畫面)、state_<n>.hex、ink_<n>.hex、cur_<n>.hex，輸出 out_<n>.rgb
//   相機資料在垂直遮沒期間用很快的時脈寫進 cam_fb，每一張只要模擬一個影格
// ---------------------------------------------------------------------------
module tb_demo;
    reg pclk = 0, cpix = 0; always #6 cpix = ~cpix;
    reg rst = 1;
    reg [15:0] img [0:307199]; reg [31:0] rg [0:1]; reg [428:0] st [0:0];

    reg v = 0; reg [15:0] pd = 0; reg [10:0] px = 0, py = 0;
    wire [9:0] cam_x, cam_y; wire [23:0] cam_rgb;
    cam_fb u_fb (.pclk(pclk), .s1_valid(v), .s1_pix(pd), .s1_x(px), .s1_y(py), .s1_match(1'b0), .s1_ign(1'b0),
        .overlay(1'b0), .flip_x(1'b0), .flip_y(1'b0), .clk_pix(cpix), .rx(cam_x), .ry(cam_y), .rgb(cam_rgb));

    wire [16:0] ia; wire [1:0] dq; wire cq, uq;
    ink_mem #(.W(2)) u_d (.clka(1'b0), .wea(1'b0), .addra(17'd0), .dina(2'd0), .douta(), .clkb(cpix), .addrb(ia), .doutb(dq));
    ink_mem #(.W(1)) u_c (.clka(1'b0), .wea(1'b0), .addra(17'd0), .dina(1'b0), .douta(), .clkb(cpix), .addrb(ia), .doutb(cq));
    ink_mem #(.W(1)) u_u (.clka(1'b0), .wea(1'b0), .addra(17'd0), .dina(1'b0), .douta(), .clkb(cpix), .addrb(ia), .doutb(uq));

    reg [428:0] ui = 0; wire [23:0] rgb; wire de, hs, vs, req;
    screen u_scr (.clk(cpix), .rst(rst), .ui_in(ui), .ui_req(req), .no_sig(1'b0),
        .cam_x(cam_x), .cam_y(cam_y), .cam_rgb(cam_rgb), .ink_addr(ia), .draw_q(dq), .calc_q(cq), .cur_q(uq),
        .rgb(rgb), .de(de), .hs(hs), .vs(vs));

    integer k, h, n, f; reg [8*20-1:0] fn;
    initial begin
        $readmemh("range.hex", rg); repeat (20) @(posedge cpix); rst = 0;
        for (k = rg[0]; k <= rg[1]; k = k + 1) begin
            @(negedge de); wait (u_scr.vc >= 480);                      // 垂直遮沒開始
            $sformat(fn, "cam_%0d.hex", k); $readmemh(fn, img);
            $sformat(fn, "state_%0d.hex", k); $readmemh(fn, st);
            $sformat(fn, "cur_%0d.hex", k); $readmemh(fn, u_u.mem);
            $sformat(fn, "ink_%0d.hex", k); if (st[0][425]) $readmemh(fn, u_c.mem); else $readmemh(fn, u_d.mem);
            ui = st[0];
            for (h = 0; h < 307200; h = h + 1) begin
                v = 1; pd = img[h]; px = h % 640; py = h / 640; #0.1 pclk = 1; #0.1 pclk = 0;
            end
            v = 0; repeat (6) begin #0.1 pclk = 1; #0.1 pclk = 0; end
            $sformat(fn, "out_%0d.rgb", k); f = $fopen(fn, "wb"); n = 0;
            while (n < 307200) begin @(posedge cpix); if (de) begin $fwrite(f, "%c%c%c", rgb[23:16], rgb[15:8], rgb[7:0]); n = n + 1; end end
            $fclose(f);
        end
        $display("PASS"); $finish;
    end
endmodule
