`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// ov5640_model : 模擬用的 OV5640 相機 (只做這個設計會用到的部分)
//   SCCB: 7 bit 位址 0x3C、16 bit 暫存器位址、讀寫、ACK；可以設定隨機不回應 (nack_pm，千分比)
//   沒有 XCLK、沒有電、或剛軟體重置 (0x3008 bit7) 時不回應
//   0x3017 / 0x3018 沒打開之前，PCLK / HREF / VSYNC / D 是高阻抗 (和真的相機一樣)
//   暫存器設定成 640x480 RGB565 並啟動 (0x3008 = 0x02) 之後才會送影像
//   為了模擬快一點，每張只送 LINES 列；畫面是灰底、一個 46x46 的紅色方塊，0x503D bit7 = 1 時換成彩條
// ---------------------------------------------------------------------------
module ov5640_model #(
    parameter integer LINES = 100,
    parameter real    PCLK_HALF = 10.0,                    // PCLK 半週期 (ns)
    parameter integer RST_NS = 20000,                      // 軟體重置後多久不回應
    parameter integer NOISE = 0                            // 1 = 畫面加一點雜訊
)(
    input  wire       power,
    input  wire [9:0] nack_pm,
    input  wire       xclk,
    input  wire       scl,
    input  wire       sda,
    output reg        sda_low,                             // 1 = 拉低 SDA
    output wire       pclk, href, vsync,
    output wire [7:0] d
);
    reg [7:0] mem [0:65535];
    integer   seed = 11, n_wr = 0, n_rd = 0, n_start = 0, n_stop = 0, n_nack = 0, i;
    reg [23:0] log [0:4095];                               // 收到的寫入，依序
    // ---------------- 電源、XCLK、重置
    real t_x = -1.0e9, t_rst = -1.0e9, t_on = -1.0e9;
    integer nx = 0;                                        // 上電後看到幾個 XCLK
    wire x_ok = (nx > 200);
    task defaults; begin
        for (i = 16'h3000; i < 16'h6000; i = i + 1) mem[i] = 8'h00;
        mem[16'h3008] = 8'h02; mem[16'h300A] = 8'h56; mem[16'h300B] = 8'h40; mem[16'h4300] = 8'hF8;
    end endtask
    initial begin sda_low = 0; defaults; end
    always @(posedge xclk) if (power) begin nx = nx + 1; t_x = $realtime; end
    always @(power) begin nx = 0; defaults; end
    wire pads = power && mem[16'h3017] == 8'hFF && mem[16'h3018] == 8'hFF;
    function ready(input integer unused); ready = power && x_ok && ($realtime - t_x < 200.0) && ($realtime - t_rst > RST_NS); endfunction

    // ---------------- SCCB
    reg        act = 0, me = 0, rd = 0, ack = 0;
    reg        mack = 0;                                   // 讀取時主控端回的第 9 位元 (1 = 不要再送了)
    reg [3:0]  n = 0;                                      // 這個 byte 已經收到幾個 SCL 上升緣
    reg [7:0]  sh = 0, tx = 0;
    integer    bytei = 0;
    reg [15:0] ptr = 0;
    always @(negedge sda) if (scl === 1'b1) begin act = 1; n = 0; bytei = 0; rd = 0; sda_low = 0; n_start = n_start + 1; end
    always @(posedge sda) if (scl === 1'b1 && act) begin act = 0; sda_low = 0; n_stop = n_stop + 1; end
    always @(posedge scl) if (act) begin if (n < 8) sh = {sh[6:0], sda}; else mack = sda; n = n + 1; end
    always @(negedge scl) if (act) begin
        if (n == 8) begin
            if (rd && bytei > 0) sda_low = 0;              // 讀取時由主控端回 ACK / NACK
            else begin
                if (bytei == 0) begin me = (sh[7:1] == 7'h3C) && ready(0); rd = sh[0]; end
                ack = me && !(nack_pm != 0 && ($unsigned($random(seed)) % 1000) < nack_pm);
                if (me && !ack) n_nack = n_nack + 1;
                if (!ack) begin me = 0; rd = 0; end        // 沒收到就不處理後面的
                sda_low = ack;
                if (ack && !rd) case (bytei)
                    0: ;
                    1: ptr[15:8] = sh;
                    2: ptr[7:0]  = sh;
                    default: begin
                        log[n_wr] = {ptr, sh}; n_wr = n_wr + 1; mem[ptr] = sh;
                        if (ptr == 16'h3008 && sh[7]) begin defaults; mem[16'h3008] = 8'h02; t_rst = $realtime; end
                        ptr = ptr + 1;
                    end
                endcase
            end
        end else if (n >= 9) begin
            if (rd && bytei > 0 && mack) begin me = 0; rd = 0; end
            n = 0; bytei = bytei + 1; sda_low = 0;
            if (rd && me) begin tx = mem[ptr]; n_rd = n_rd + 1; ptr = ptr + 1; sda_low = !tx[7]; end
        end else if (rd && me && bytei > 0) sda_low = !tx[7 - n];
    end

    // ---------------- 影像
    wire run = pads && x_ok && mem[16'h3008] == 8'h02 && mem[16'h4300] == 8'h61 &&
               {mem[16'h3808], mem[16'h3809]} == 16'd640 && {mem[16'h380A], mem[16'h380B]} == 16'd480;
    reg pc = 0, hr = 0, vs = 0; reg [7:0] dd = 0;
    assign pclk = pads ? pc : 1'bz; assign href = pads ? hr : 1'bz; assign vsync = pads ? vs : 1'bz; assign d = pads ? dd : 8'hzz;
    always begin #(PCLK_HALF) if (run && $realtime - t_x < 200.0) pc = ~pc; end       // XCLK 停了 PCLK 也會停
    integer x = 0, y = -20, frames = 0;
    reg [15:0] px;
    always @(negedge pc) begin
        vs = (y == -20) && x < 400;
        hr = (y >= 0) && (x < 1280);
        px = (x/2 >= 200 && x/2 < 246 && y >= 30 && y < 76) ? {5'd24, 6'd4, 5'd5} : 16'h8410;
        if (mem[16'h503D][7]) case (x / 160)                   // 測試彩條: 白黃青綠紫紅藍黑
            0: px = 16'hFFFF; 1: px = 16'hFFE0; 2: px = 16'h07FF; 3: px = 16'h07E0; 4: px = 16'hF81F; 5: px = 16'hF800; 6: px = 16'h001F; default: px = 16'h0000;
        endcase
        else if (NOISE) px = px ^ ($random(seed) & 16'h0843);
        dd = hr ? (x[0] ? px[7:0] : px[15:8]) : 8'h00;
        if (x == 1310) begin x = 0; if (y == LINES - 1) begin y = -20; frames = frames + 1; end else y = y + 1; end
        else x = x + 1;
    end
    always @(posedge run) begin x = 0; y = -20; end
endmodule
