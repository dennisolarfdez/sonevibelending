// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

contract VIBEMock is ERC20 {
    constructor() ERC20("SoneVibe Governance Token", "VIBE") {
        _mint(msg.sender, 1000000 * 10 ** decimals()); // Mina 1 millón de tokens al deployer
    }
}