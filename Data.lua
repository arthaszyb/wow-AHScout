-- BagWorth: built-in vendor knowledge
-- The vendor price in the client data is not always honored by the server's vendors.
--   vendorBuys:   items wuxianwow.com confirmed (by the game's rules) that vendors buy -- snapshot of 2026-11-26.
--   vendorRefuses: items known to show a vendor price that vendors refuse.
-- Both are only a starting point: BagWorth also learns from your own sales (Vendor.lua).
local ADDON, ns = ...
ns.DATA = {
  vendorBuys = {
    [728]=true, [756]=true, [789]=true, [804]=true, [827]=true, [828]=true, [857]=true, [863]=true, [864]=true, [865]=true,
    [866]=true, [1207]=true, [1296]=true, [1457]=true, [1465]=true, [1613]=true, [1640]=true, [1958]=true, [2015]=true, [2072]=true,
    [2077]=true, [2080]=true, [2657]=true, [2697]=true, [2699]=true, [2782]=true, [2819]=true, [2982]=true, [2986]=true, [3045]=true,
    [3065]=true, [3069]=true, [3185]=true, [3197]=true, [3201]=true, [3206]=true, [3208]=true, [3301]=true, [3402]=true, [3403]=true,
    [3485]=true, [3680]=true, [3681]=true, [3683]=true, [3737]=true, [3842]=true, [3869]=true, [3873]=true, [4038]=true, [4042]=true,
    [4046]=true, [4047]=true, [4057]=true, [4062]=true, [4066]=true, [4096]=true, [4238]=true, [4245]=true, [4250]=true, [4324]=true,
    [4326]=true, [4334]=true, [4498]=true, [4555]=true, [4695]=true, [4722]=true, [4732]=true, [4734]=true, [5213]=true, [5571]=true,
    [5572]=true, [5573]=true, [5574]=true, [5575]=true, [5576]=true, [5961]=true, [5964]=true, [6309]=true, [6383]=true, [6399]=true,
    [6402]=true, [6405]=true, [6409]=true, [6413]=true, [6416]=true, [6426]=true, [6579]=true, [6580]=true, [6716]=true, [6826]=true,
    [7046]=true, [7053]=true, [7058]=true, [7062]=true, [7111]=true, [7112]=true, [7331]=true, [7354]=true, [7364]=true, [7374]=true,
    [7418]=true, [7423]=true, [7428]=true, [7429]=true, [7430]=true, [7450]=true, [7554]=true, [7610]=true, [7920]=true, [7956]=true,
    [8106]=true, [8146]=true, [8188]=true, [8193]=true, [8199]=true, [8202]=true, [8212]=true, [8215]=true, [8251]=true, [8263]=true,
    [8399]=true, [9249]=true, [9327]=true, [9784]=true, [9810]=true, [9907]=true, [9998]=true, [9999]=true, [10056]=true, [10424]=true,
    [10450]=true, [10601]=true, [10604]=true, [11150]=true, [11152]=true, [11416]=true, [11997]=true, [14103]=true, [14432]=true, [14489]=true,
    [14506]=true, [15212]=true, [15222]=true, [15223]=true, [15226]=true, [15230]=true, [15233]=true, [15254]=true, [15256]=true, [15260]=true,
    [15261]=true, [15269]=true, [15270]=true, [15284]=true, [15287]=true, [15322]=true, [15732]=true, [15746]=true, [15765]=true, [15918]=true,
    [15933]=true, [16251]=true, [252467]=true, [252545]=true, [252582]=true, [252929]=true, [254100]=true, [254104]=true, [255727]=true, [264219]=true,
    [264224]=true, [273125]=true, [282712]=true,
  },
  vendorRefuses = {
    [5530] = true, -- Blinding Powder: client says 1s 25c, vendors refuse it
  },
}
