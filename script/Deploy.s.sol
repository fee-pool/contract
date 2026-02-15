// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {PrizePoolDemo} from "../src/PrizePoolDemo.sol";

contract Deploy is Script {
    function run() external {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        address oracleAddr = vm.envAddress("ORACLE_ADDRESS");

        // Demo parameters: 6-min window, 2 winners, 1% fee, 1-hour grace
        uint256 poolStart = block.timestamp + 60; // starts in 1 min
        uint256 poolEnd = poolStart + 360; // 6-min window
        uint256 nWinners = 2;
        uint256 feeBps = 100; // 1%
        uint256 gracePeriod = 3600; // 1 hour

        vm.startBroadcast(deployerKey);

        PrizePoolDemo pool = new PrizePoolDemo(
            oracleAddr,
            poolStart,
            poolEnd,
            nWinners,
            feeBps,
            gracePeriod
        );

        vm.stopBroadcast();

        console.log("PrizePoolDemo deployed at:", address(pool));
        console.log("  poolStart:", poolStart);
        console.log("  poolEnd:  ", poolEnd);
        console.log("  oracle:   ", oracleAddr);
    }
}
